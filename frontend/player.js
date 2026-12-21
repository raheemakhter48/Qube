import { connectSpotify } from './spotify.js';
import { readLikedSongs } from './csv.js';
import { openVault, sealVault } from './vault.js';

export function mountPlayer(root) {
  const lifecycle = new AbortController();
  const get = (id) => root.querySelector(`#${id}`);
  const listen = (id, event, handler) => get(id).addEventListener(event, handler, { signal: lifecycle.signal });
  const audio = get('audio');
  let signedIn = false;
  let authVersion = 0;
  let sessionCheck;
  let spotify;
  let spotifyConnection;
  let saved;
  let vault;
  let cloud = { likes: [], playlists: [] };
  let authMode = 'login';
  let busy = false;
  let searchVersion = 0;
  let playVersion = 0;
  let queue = [];
  let current = -1;

  // Phase 00 versioned (v1) event tracking matching Flutter's contract
  const sessionId = `sess_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 10)}`;
  const CONSENT_KEY = 'qube_analytics_consent';
  let analyticsConsent = globalThis.localStorage?.getItem(CONSENT_KEY) === 'true';
  let pendingEvents = [];
  let activeTrackMilestones = { trackId: null, m50: false, m90: false };

  function makeEventId() {
    return `evt_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 10)}`;
  }

  async function sendEvent(track, eventName, options = {}) {
    if (!analyticsConsent || !track?.id) return;
    const durationMs = Number.isFinite(audio.duration) && audio.duration > 0
      ? Math.round(audio.duration * 1000)
      : (track.durationSeconds ? Math.round(track.durationSeconds * 1000) : null);
    const playedMs = Number.isFinite(audio.currentTime) && audio.currentTime > 0
      ? Math.round(audio.currentTime * 1000)
      : 0;
    const completionRatio = durationMs && durationMs > 0
      ? Math.max(0, Math.min(1, playedMs / durationMs))
      : 0;
    const isNonSkipFailure = eventName === 'stream_error' ||
      eventName === 'interruption' ||
      eventName === 'buffering' ||
      options.skipReason === 'stream_error' ||
      options.skipReason === 'interruption' ||
      options.skipReason === 'buffering';

    const payload = {
      schema_version: 'v1',
      event_id: options.eventId ?? makeEventId(),
      session_id: sessionId,
      track_id: track.id,
      event: eventName,
      duration_ms: durationMs,
      played_ms: playedMs,
      completion_ratio: completionRatio,
      liked: typeof options.liked === 'boolean' ? options.liked : null,
      skipped: isNonSkipFailure ? false : eventName === 'skip',
      skip_reason: options.skipReason ?? null,
      source: options.source ?? 'web_player',
      impression_id: options.impressionId ?? null,
      queue_position: typeof options.queuePosition === 'number' ? options.queuePosition : (current >= 0 ? current : null),
      device: 'web',
      local_hour: new Date().getHours(),
      language: options.language ?? null,
      model_version: 'v1',
      timestamp: new Date().toISOString(),
    };

    if (!signedIn) return;
    const version = authVersion;
    try {
      await api('events', 'POST', payload);
      if (version === authVersion && pendingEvents.length) {
        const batch = pendingEvents.splice(0, pendingEvents.length);
        for (const item of batch) {
          if (version !== authVersion) break;
          try {
            await api('events', 'POST', item);
          } catch {
            if (version === authVersion && pendingEvents.length < 200) pendingEvents.push(item);
            break;
          }
        }
      }
    } catch {
      if (version === authVersion && pendingEvents.length < 200) pendingEvents.push(payload);
    }
  }

  async function api(path, method = 'GET', body) {
    const requestVersion = authVersion;
    const headers = {};
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    let response;
    try {
      response = await fetch(`/qube-api/${path}`, {
        method, headers, body: JSON.stringify(body), credentials: 'same-origin',
        cache: 'no-store', redirect: 'error', signal: lifecycle.signal,
      });
    } catch (error) {
      if (lifecycle.signal.aborted) throw error;
      throw new Error('Cannot reach the Qube API. Check the API address and server.');
    }
    const data = await response.json();
    if (response.status === 401 && signedIn && requestVersion === authVersion &&
        path !== 'auth/session' && path !== 'auth/logout') {
      void restoreAccount();
    }
    if (!response.ok) throw new Error(
      typeof data.message === 'string' ? data.message : 'Qube could not complete this request.',
    );
    return data;
  }

  async function libraryAction(action, statusId = 'library-status') {
    if (busy) return;
    busy = true;
    const controls = ['account', 'unlock', 'library', 'logout', 'cloud-library', 'save-playlist'].map(get);
    controls.forEach((element) => { element.inert = true; });
    const status = get(statusId);
    status.textContent = '';
    try {
      await action();
    } catch (error) {
      if (!lifecycle.signal.aborted) status.textContent = error.message;
    } finally {
      busy = false;
      controls.forEach((element) => { element.inert = false; });
    }
  }

  function trackRow(track) {
    const row = document.createElement('li');
    const details = document.createElement('div');
    const title = document.createElement('strong');
    const artist = document.createElement('small');
    const cover = document.createElement('span');
    cover.className = 'cover';
    cover.setAttribute('aria-hidden', 'true');
    cover.textContent = '♫';
    if (typeof track.artwork === 'string' && /^https:\/\//i.test(track.artwork)) {
      const image = document.createElement('img');
      image.alt = '';
      image.loading = 'lazy';
      image.referrerPolicy = 'no-referrer';
      image.src = track.artwork;
      image.addEventListener('error', () => image.remove(), { once: true });
      cover.append(image);
    }
    title.textContent = track.title;
    artist.textContent = track.artist;
    details.append(title, artist);
    row.append(cover, details);
    return row;
  }

  function addButton(row, label, action) {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = label;
    button.addEventListener('click', action);
    row.append(button);
  }

  function renderLibrary() {
    get('library-guest').hidden = signedIn;
    get('logout').hidden = !signedIn;
    get('open-account').hidden = signedIn;
    get('unlock').hidden = !signedIn || Boolean(vault);
    get('library').hidden = !vault;
    get('cloud-library').hidden = !signedIn;
    get('save-playlist').hidden = !signedIn || !queue.length;
    const creating = Boolean(saved && !saved.envelope);
    get('confirm-label').hidden = !creating;
    get('unlock').elements.confirmation.disabled = !creating;
    get('unlock').elements.confirmation.required = creating;
    get('unlock-button').textContent = creating ? 'Create encrypted library' : 'Unlock library';
    get('passphrase-note').textContent = creating
      ? 'Choose a separate passphrase of at least 16 characters. Qube cannot recover it.'
      : 'Enter the passphrase you chose for this library.';
    const count = vault?.tracks.length ?? 0;
    get('imported-songs-title').textContent = `Imported songs (${count})`;
    get('add-to-app').disabled = count === 0;
    renderImportedSongs();
  }

  function renderImportedSongs() {
    const list = get('liked');
    list.replaceChildren();
    if (!get('imported-songs').open) return;
    const tracks = vault?.tracks ?? [];
    for (const track of tracks) {
      const row = trackRow(track);
      if (track.id) addButton(row, 'Play', () => {
        const linked = tracks.filter((item) => item.id);
        void play(linked, linked.indexOf(track));
      });
      addButton(row, track.id ? 'Change match' : 'Find match', () => {
        const query = `${track.title} ${track.artist}`.slice(0, 120);
        get('query').value = query;
        void search(query, track);
      });
      list.append(row);
    }
  }

  async function refreshCloud(openPlaylistId) {
    cloud = await api('library');
    renderCloud(openPlaylistId);
  }

  function sourceLink(key) {
    const spotify = /^spotify-link:([A-Za-z0-9]{22})$/.exec(key ?? '');
    if (spotify) return ['Open on Spotify', `https://open.spotify.com/playlist/${spotify[1]}`];
    const youtube = /^youtube-link:([A-Za-z0-9_-]{10,100})$/.exec(key ?? '');
    if (youtube) return ['Open in YouTube Music', `https://music.youtube.com/playlist?list=${youtube[1]}`];
    return null;
  }

  function renderCloud(openPlaylistId) {
    const likes = get('cloud-likes');
    const playlists = get('cloud-playlists');
    likes.replaceChildren();
    playlists.replaceChildren();
    for (const [index, track] of cloud.likes.entries()) {
      const row = trackRow(track);
      addButton(row, 'Play', () => void play(cloud.likes, index));
      addButton(row, 'Unlike', () => void libraryAction(async () => {
        await api('likes', 'POST', { trackId: track.id, liked: false });
        await refreshCloud();
      }));
      likes.append(row);
    }
    if (!cloud.likes.length) {
      const empty = document.createElement('li');
      empty.textContent = 'No cloud likes yet.';
      likes.append(empty);
    }
    for (const playlist of cloud.playlists) {
      const details = document.createElement('details');
      details.open = openPlaylistId === playlist.id;
      const summary = document.createElement('summary');
      summary.textContent = `${playlist.name} · ${playlist.tracks.length} tracks`;
      details.append(summary);
      const source = sourceLink(playlist.sourceKey);
      if (source) {
        const link = document.createElement('a');
        [link.textContent, link.href] = source;
        link.target = '_blank';
        link.rel = 'noopener noreferrer';
        details.append(link);
      }
      const tracks = document.createElement('ul');
      tracks.className = 'track-list';
      const playable = playlist.tracks.filter((track) => !track.unavailable);
      let playableIndex = 0;
      for (const track of playlist.tracks) {
        const row = trackRow(track);
        if (track.unavailable) {
          const status = document.createElement('small');
          status.textContent = 'Unavailable in source';
          row.append(status);
        } else {
          const index = playableIndex++;
          addButton(row, 'Play', () => void play(playable, index));
        }
        tracks.append(row);
      }
      details.append(tracks);
      playlists.append(details);
    }
    if (!cloud.playlists.length) playlists.textContent = 'No cloud playlists yet.';
  }

  function addCloudLike(row, track) {
    addButton(row, 'Like', () => {
      if (!signedIn) {
        openAuth();
        return;
      }
      void libraryAction(async () => {
        await api('likes', 'POST', { trackId: track.id, liked: true });
        void sendEvent(track, 'like', { liked: true, source: 'catalog' });
        await refreshCloud();
        const buttons = row.querySelectorAll('button');
        for (const button of buttons) {
          if (button.textContent === 'Like') button.textContent = 'Liked';
        }
      });
    });
  }

  async function saveTracks(tracks) {
    const envelope = await sealVault(vault, tracks);
    const { revision } = await api('web-vault', 'PUT', { envelope, revision: saved.revision });
    saved = { envelope, revision };
    vault.tracks = tracks;
    renderLibrary();
  }

  function lock() {
    vault = undefined;
    get('imported-songs').open = false;
    searchVersion++;
    playVersion++;
    get('search').reset();
    get('results').replaceChildren();
    get('catalog-status').textContent = '';
    queue = [];
    current = -1;
    audio.pause();
    audio.removeAttribute('src');
    audio.load();
    get('next').disabled = true;
    get('previous').disabled = true;
    renderQueue();
    get('now-playing').textContent = 'Nothing playing';
    get('play-status').textContent = '';
    renderLibrary();
  }

  function clearAccount() {
    authVersion++;
    signedIn = false;
    pendingEvents = [];
    spotifyConnection?.abort();
    spotify = undefined;
    saved = undefined;
    cloud = { likes: [], playlists: [] };
    get('spotify-status').textContent = '';
    get('csv-status').textContent = '';
    get('connect-spotify').textContent = 'Connect Spotify';
    get('identity').textContent = '';
    renderCloud();
    lock();
  }

  function applyAccount(account, library) {
    authVersion++;
    signedIn = true;
    get('identity').textContent = account.email;
    if (library) {
      cloud = library;
      renderCloud();
    }
    renderLibrary();
  }

  function restoreAccount() {
    sessionCheck ??= checkSession().finally(() => { sessionCheck = undefined; });
    return sessionCheck;
  }

  async function checkSession() {
    const version = authVersion;
    const controls = [get('open-account'), get('library-sign-in')];
    for (const control of controls) control.disabled = true;
    try {
      const { account, library } = await api('auth/session');
      if (lifecycle.signal.aborted || version !== authVersion) return;
      if (!account) {
        if (signedIn) clearAccount();
        return;
      }
      if (!signedIn || get('identity').textContent !== account.email) {
        if (signedIn) clearAccount();
        applyAccount(account, library);
        if (get('auth-screen').open) get('auth-screen').close();
        const restoredVersion = authVersion;
        const vaultState = await api('web-vault');
        if (restoredVersion === authVersion && !lifecycle.signal.aborted) {
          saved = vaultState;
          renderLibrary();
        }
      }
    } catch (error) {
      if (!lifecycle.signal.aborted) get('library-status').textContent = error.message;
    } finally {
      if (!lifecycle.signal.aborted) {
        for (const control of controls) control.disabled = false;
      }
    }
  }

  function setPasswordVisible(visible) {
    get('auth-password').type = visible ? 'text' : 'password';
    get('show-password').textContent = visible ? 'Hide' : 'Show';
    get('show-password').setAttribute('aria-pressed', String(visible));
  }

  function showAuthMode(mode) {
    authMode = mode;
    const register = mode === 'register';
    get('auth-title').textContent = register ? 'Create your Qube account' : 'Sign in to Qube';
    get('auth-submit').textContent = register ? 'Create account' : 'Sign in';
    get('auth-switch').textContent = register ? 'Already have an account? Sign in' : 'Create a Qube account';
    get('auth-password').autocomplete = register ? 'new-password' : 'current-password';
    if (register) get('auth-password').minLength = 12;
    else get('auth-password').removeAttribute('minlength');
    get('auth-password').value = '';
    get('password-hint').hidden = !register;
    get('auth-status').textContent = '';
    setPasswordVisible(false);
  }

  function openAuth() {
    const dialog = get('auth-screen');
    if (dialog.open || sessionCheck || signedIn) return;
    showAuthMode('login');
    dialog.showModal();
    get('auth-email').focus();
  }

  listen('auth-switch', 'click', () => showAuthMode(authMode === 'login' ? 'register' : 'login'));
  listen('show-password', 'click', () => setPasswordVisible(get('auth-password').type === 'password'));
  listen('close-auth', 'click', () => {
    if (!busy) get('auth-screen').close();
  });
  listen('auth-screen', 'cancel', (event) => {
    if (busy) event.preventDefault();
  });
  listen('auth-screen', 'close', () => {
    get('auth-password').value = '';
    setPasswordVisible(false);
  });
  listen('account', 'submit', (event) => {
    event.preventDefault();
    void libraryAction(async () => {
      if (!globalThis.crypto?.subtle) throw new Error('Use HTTPS or a localhost address to sign in.');
      const fields = get('account').elements;
      const email = fields.email.value.trim();
      const password = fields.password.value;
      fields.password.value = '';
      const account = await api(`auth/${authMode}`, 'POST', { email, password });
      applyAccount(account);
      get('auth-screen').close();
      showPanel('library');
      get('library-title').focus();
      const results = await Promise.allSettled([
        refreshCloud(),
        api('web-vault').then((data) => {
          saved = data;
          renderLibrary();
        }),
      ]);
      if (results.some((result) => result.status === 'rejected')) {
        get('library-status').textContent = 'Signed in. Refresh the cloud library or retry unlocking the private library.';
      }
    }, 'auth-status');
  });

  listen('unlock', 'submit', (event) => {
    event.preventDefault();
    void libraryAction(async () => {
      const fields = get('unlock').elements;
      const passphrase = fields.passphrase.value;
      const confirmation = fields.confirmation.value;
      get('unlock').reset();
      saved = await api('web-vault');
      renderLibrary();
      if (!saved.envelope && (passphrase.length < 16 || passphrase !== confirmation)) {
        throw new Error('Enter the same passphrase of at least 16 characters in both fields.');
      }
      vault = await openVault(passphrase, saved.envelope);
      if (!saved.envelope) {
        try {
          await saveTracks([]);
        } catch (error) {
          vault = undefined;
          throw error;
        }
      }
      renderLibrary();
    }, 'csv-status');
  });

  listen('lock', 'click', () => {
    lock();
    get('csv-status').textContent = 'Library locked.';
  });
  listen('logout', 'click', () => {
    void libraryAction(async () => {
      try {
        await api('auth/logout', 'POST');
      } finally {
        clearAccount();
      }
    });
  });

  listen('csv', 'change', (event) => {
    const file = event.target.files[0];
    event.target.value = '';
    if (!file) return;
    void libraryAction(async () => {
      if (file.size > 5 * 1024 * 1024) throw new Error('Choose a CSV up to 5 MB.');
      const { tracks, skipped } = readLikedSongs(await file.text());
      const key = (track) => JSON.stringify([track.title, track.artist]).normalize('NFC').toLowerCase();
      const merged = new Map(vault.tracks.map((track) => [key(track), track]));
      const previousCount = merged.size;
      let updated = 0;
      for (const track of tracks) {
        const id = key(track);
        const existing = merged.get(id);
        if (!existing) merged.set(id, track);
        else {
          const next = { ...existing, ...track };
          if (JSON.stringify(existing) !== JSON.stringify(next)) {
            updated++;
            merged.set(id, next);
          }
        }
      }
      const added = merged.size - previousCount;
      if (added || updated) await saveTracks([...merged.values()]);
      get('csv-status').textContent =
        `Added ${added} tracks. Updated ${updated}. Skipped ${skipped} incomplete rows.`;
    }, 'csv-status');
  });

  listen('imported-songs', 'toggle', renderImportedSongs);
  listen('add-to-app', 'click', () => {
    if (!vault?.tracks.length) return;
    void libraryAction(async () => {
      const tracks = vault.tracks.map((track) => track.id
        ? { trackId: track.id }
        : { title: track.title, artist: track.artist, durationSeconds: track.durationSeconds,
            album: track.album, isrc: track.isrc });
      const result = await api('library/imported-likes', 'PUT', { tracks });
      get('csv-status').textContent = `${result.count} songs added. Open Library → Imported in Qube mobile.`;
    }, 'csv-status');
  });

  async function search(query, imported) {
    showPanel('search');
    const trimmed = query.trim();
    if (!trimmed) return;
    if (!imported) saveSearchHistory(trimmed);
    const version = ++searchVersion;
    const results = get('results');
    results.replaceChildren();
    get('catalog-status').textContent = 'Searching…';
    try {
      const { tracks } = await api(`search?q=${encodeURIComponent(trimmed)}`);
      if (version !== searchVersion) return;
      let playable = tracks.filter((track) => track.streamable);
      if (searchFilter === 'artists') {
        const seen = new Set();
        playable = playable.filter((t) => {
          const key = (t.artist || '').toLowerCase();
          if (!key || seen.has(key)) return false;
          seen.add(key);
          return true;
        });
      } else if (searchFilter === 'albums') {
        const seen = new Set();
        playable = playable.filter((t) => {
          const key = (t.album || t.title || '').toLowerCase();
          if (!key || seen.has(key)) return false;
          seen.add(key);
          return true;
        });
      }
      get('catalog-status').textContent = playable.length
        ? (imported ? 'Choose the correct recording for your imported song.' : '')
        : 'No playable recordings found.';
      for (const [index, track] of playable.entries()) {
        const row = trackRow(track);
        addButton(row, 'Play', () => void play(playable, index));
        addCloudLike(row, track);
        if (imported) addButton(row, 'Link recording', () => {
          void libraryAction(async () => {
            const position = vault?.tracks.findIndex((item) =>
              item.title === imported.title && item.artist === imported.artist);
            if (position === undefined || position < 0) throw new Error('Unlock your library first.');
            const updated = [...vault.tracks];
            updated[position] = { ...updated[position], id: track.id };
            await saveTracks(updated);
            get('library-status').textContent = `Linked ${imported.title}.`;
          });
        });
        results.append(row);
      }
    } catch (error) {
      if (version === searchVersion) get('catalog-status').textContent = error.message;
    }
  }

  async function play(tracks, index) {
    const track = tracks[index];
    if (!track) return;
    const version = ++playVersion;
    queue = tracks;
    current = index;
    get('next').disabled = current + 1 >= queue.length;
    get('previous').disabled = current <= 0;
    renderQueue();
    get('now-playing').textContent = track.title;
    get('play-status').textContent = 'Loading…';
    syncCustomPlayerUi();
    audio.pause();
    audio.removeAttribute('src');
    audio.load();
    try {
      const { sources } = await api(`playback/${encodeURIComponent(track.id)}`);
      if (version !== playVersion) return;
      const source = sources.find(({ url }) => /^https:\/\//i.test(url));
      if (!source) throw new Error('This recording has no available stream.');
      audio.src = source.url;
      await audio.play();
      activeTrackMilestones = { trackId: track.id, m50: false, m90: false };
      void sendEvent(track, 'play', { queuePosition: index });
      if (version === playVersion) get('play-status').textContent = '';
    } catch (error) {
      if (version === playVersion) {
        get('play-status').textContent =
          error.name === 'NotAllowedError' ? 'Press play to start the track.' : error.message;
        if (error.name !== 'NotAllowedError') {
          void sendEvent(track, 'stream_error', { skipReason: 'stream_error', queuePosition: index });
        }
      }
    }
  }

  function renderRightPanel() {
    const active = queue[current];
    const cover = get('panel-cover');
    const title = get('panel-title');
    const artist = get('panel-artist');
    const list = get('panel-queue');
    if (!cover || !title || !artist || !list) return;
    if (active) {
      title.textContent = active.title;
      artist.textContent = active.artist;
      cover.replaceChildren();
      if (typeof active.artwork === 'string' && /^https:\/\//i.test(active.artwork)) {
        const img = document.createElement('img');
        img.src = active.artwork;
        img.alt = '';
        img.referrerPolicy = 'no-referrer';
        img.addEventListener('error', () => { cover.textContent = '♪'; }, { once: true });
        cover.append(img);
      } else {
        cover.textContent = '♪';
      }
    }
    list.replaceChildren();
    const upcoming = queue.slice(current + 1, current + 7);
    for (const [offset, track] of upcoming.entries()) {
      const row = trackRow(track);
      addButton(row, 'Play', () => void play(queue, current + 1 + offset));
      list.append(row);
    }
  }

  function renderQueue() {
    const list = get('queue-list');
    list.replaceChildren();
    get('queue-empty').hidden = queue.length > 0;
    get('save-playlist').hidden = !signedIn || !queue.length;
    for (const [index, track] of queue.entries()) {
      const row = trackRow(track);
      if (index === current) row.setAttribute('aria-current', 'true');
      addButton(row, index === current ? 'Replay' : 'Play', () => {
        if (index === current) void sendEvent(track, 'repeat', { queuePosition: index });
        void play(queue, index);
      });
      addCloudLike(row, track);
      list.append(row);
    }
    renderRightPanel();
  }

  const PANELS = ['home', 'search', 'explore', 'ai', 'library', 'queue', 'settings'];
  let searchFilter = 'all';
  let searchTimer = null;
  const HISTORY_KEY = 'qube_search_history';

  function getSearchHistory() {
    try {
      const raw = globalThis.localStorage?.getItem(HISTORY_KEY);
      const parsed = raw ? JSON.parse(raw) : [];
      return Array.isArray(parsed) ? parsed.filter((s) => typeof s === 'string').slice(0, 8) : [];
    } catch { return []; }
  }

  function saveSearchHistory(term) {
    const items = [term, ...getSearchHistory().filter((t) => t.toLowerCase() !== term.toLowerCase())].slice(0, 8);
    try { globalThis.localStorage?.setItem(HISTORY_KEY, JSON.stringify(items)); } catch {}
    renderSearchHistory();
  }

  function renderSearchHistory() {
    const wrap = get('search-history');
    if (!wrap) return;
    wrap.replaceChildren();
    const items = getSearchHistory();
    if (!items.length) return;
    for (const term of items) {
      const chip = document.createElement('button');
      chip.type = 'button';
      chip.className = 'filter-pill';
      chip.textContent = term;
      chip.addEventListener('click', () => {
        get('query').value = term;
        void search(term);
      });
      wrap.append(chip);
    }
    const clear = document.createElement('button');
    clear.type = 'button';
    clear.className = 'filter-pill';
    clear.textContent = 'Clear history';
    clear.addEventListener('click', () => {
      try { globalThis.localStorage?.removeItem(HISTORY_KEY); } catch {}
      renderSearchHistory();
    });
    wrap.append(clear);
  }

  function showPanel(active, updateHash = true) {
    const target = PANELS.includes(active) ? active : 'home';
    for (const panel of PANELS) {
      const el = get(`${panel}-panel`);
      const button = get(`nav-${panel}`);
      if (el) el.hidden = panel !== target;
      if (button) {
        if (panel === target) button.setAttribute('aria-current', 'page');
        else button.removeAttribute('aria-current');
      }
    }
    if (updateHash && globalThis.location && globalThis.location.hash !== `#${target}`) {
      globalThis.history?.pushState(null, '', `#${target}`);
    }
  }

  async function loadTrending() {
    const status = get('home-status');
    const list = get('trending');
    status.textContent = 'Loading tracks…';
    try {
      let playable = [];
      try {
        const home = await api('home');
        if (lifecycle.signal.aborted) return;
        const recs = Array.isArray(home.recommendations) ? home.recommendations : [];
        const trend = Array.isArray(home.trending) ? home.trending : [];
        playable = [...recs, ...trend].filter((track) => track.streamable).slice(0, 12);
      } catch {
        const { tracks } = await api('trending');
        if (lifecycle.signal.aborted) return;
        playable = tracks.filter((track) => track.streamable).slice(0, 12);
      }
      list.replaceChildren();
      const impressionId = makeEventId();
      for (const [index, track] of playable.entries()) {
        const row = trackRow(track);
        addButton(row, 'Play', () => void play(playable, index));
        addCloudLike(row, track);
        list.append(row);
        void sendEvent(track, 'impression', { source: 'home', impressionId, queuePosition: index });
      }
      status.textContent = playable.length ? '' : 'No trending tracks available. Try searching the catalog.';
    } catch (error) {
      if (!lifecycle.signal.aborted) status.textContent = error.message;
    }
  }

  const nav = get('main-nav');
  const menuBtn = get('mobile-menu-btn');
  const menuClose = get('mobile-menu-close');
  const navBackdrop = get('nav-backdrop');

  function setDrawerOpen(open) {
    if (!nav || !menuBtn || !navBackdrop) return;
    nav.classList.toggle('open', open);
    navBackdrop.hidden = !open;
    menuBtn.setAttribute('aria-expanded', String(open));
  }

  if (menuBtn) listen('mobile-menu-btn', 'click', () => setDrawerOpen(!nav.classList.contains('open')));
  if (menuClose) listen('mobile-menu-close', 'click', () => setDrawerOpen(false));
  if (navBackdrop) listen('nav-backdrop', 'click', () => setDrawerOpen(false));

  for (const panel of PANELS) {
    listen(`nav-${panel}`, 'click', () => {
      setDrawerOpen(false);
      showPanel(panel);
      if (panel === 'search') get('query').focus();
    });
  }
  const toggleRight = get('toggle-right');
  const rightPanel = get('right-panel');
  if (toggleRight && rightPanel) {
    listen('toggle-right', 'click', () => {
      const willHide = !rightPanel.hidden;
      rightPanel.hidden = willHide;
      toggleRight.setAttribute('aria-pressed', String(!willHide));
    });
  }
  for (const card of root.querySelectorAll('[data-genre-query]')) {
    card.addEventListener('click', () => {
      const q = card.getAttribute('data-genre-query');
      if (!q) return;
      get('query').value = q;
      void search(q);
    }, { signal: lifecycle.signal });
  }
  for (const pill of root.querySelectorAll('[data-search-filter]')) {
    pill.addEventListener('click', () => {
      searchFilter = pill.getAttribute('data-search-filter') || 'all';
      for (const other of root.querySelectorAll('[data-search-filter]')) {
        other.setAttribute('aria-pressed', String(other === pill));
      }
      if (get('query').value.trim()) void search(get('query').value);
    }, { signal: lifecycle.signal });
  }
  listen('query', 'input', () => {
    clearTimeout(searchTimer);
    const val = get('query').value.trim();
    if (!val) return;
    searchTimer = setTimeout(() => void search(val), 350);
  });
  globalThis.addEventListener('hashchange', () => {
    const hash = globalThis.location.hash.replace(/^#/, '');
    showPanel(hash || 'home', false);
  }, { signal: lifecycle.signal });
  renderSearchHistory();
  if (globalThis.location.hash) {
    showPanel(globalThis.location.hash.replace(/^#/, ''), false);
  }
  listen('open-account', 'click', openAuth);
  listen('library-sign-in', 'click', openAuth);
  listen('refresh-cloud', 'click', () => void libraryAction(refreshCloud));
  function isSpotifyPlaylist() {
    try {
      return new URL(get('playlist-link').value).hostname === 'open.spotify.com';
    } catch {
      return false;
    }
  }

  function updatePlaylistAuthorization() {
    get('spotify-authorization').hidden = !isSpotifyPlaylist();
  }

  listen('playlist-link', 'input', updatePlaylistAuthorization);
  listen('playlist-link', 'change', updatePlaylistAuthorization);
  listen('connect-spotify', 'click', () => {
    if (!signedIn || spotifyConnection) return;
    const button = get('connect-spotify');
    const status = get('spotify-status');
    const connection = new AbortController();
    spotifyConnection = connection;
    spotify = undefined;
    button.disabled = true;
    status.textContent = 'Approve playlist access in the Spotify window.';
    void connectSpotify(connection.signal).then((session) => {
      if (connection.signal.aborted) return;
      spotify = session;
      button.textContent = 'Reconnect Spotify';
      status.textContent = 'Spotify connected. You can import the playlist now.';
    }).catch((error) => {
      if (!connection.signal.aborted) {
        button.textContent = 'Connect Spotify';
        status.textContent = error.message;
      }
    }).finally(() => {
      spotifyConnection = undefined;
      button.disabled = false;
    });
  });
  listen('playlist-import-form', 'submit', (event) => {
    event.preventDefault();
    if (!signedIn) return;
    void libraryAction(async () => {
      const status = get('playlist-import-status');
      const spotifyPlaylist = isSpotifyPlaylist();
      if (spotifyPlaylist && (!spotify || spotify.expiresAt <= Date.now() + 60_000)) {
        updatePlaylistAuthorization();
        status.textContent = 'Select Connect Spotify before importing this playlist.';
        return;
      }
      status.textContent = 'Reading playlist pages…';
      try {
        const imported = await api('library/import-link', 'POST', {
          url: get('playlist-link').value.trim(),
          spotifyAccessToken: spotifyPlaylist ? spotify.token : undefined,
        });
        status.textContent = `Imported ${imported.count} tracks into “${imported.name}”.` +
          (imported.unavailable ? ` ${imported.unavailable} unavailable in the source.` : '');
        await refreshCloud(imported.id);
      } catch (error) {
        status.textContent = error.message;
      }
    });
  });
  listen('save-playlist', 'submit', (event) => {
    event.preventDefault();
    const name = get('playlist-name').value.trim();
    const tracks = queue.map(({ id }) => ({ trackId: id }));
    if (!name || !tracks.length) return;
    void libraryAction(async () => {
      const status = get('playlist-status');
      status.textContent = 'Saving…';
      try {
        await api('library/import', 'POST', { name, tracks });
        for (const track of queue) {
          void sendEvent(track, 'save', { source: 'playlist_save' });
        }
        get('save-playlist').reset();
        status.textContent = 'Saved to your Qube account.';
      } catch (error) {
        status.textContent = error.message;
        return;
      }
      await refreshCloud();
    });
  });
  listen('browse', 'click', () => {
    if (!get('trending').children.length) void loadTrending();
    get('trending-title').scrollIntoView({ block: 'start', behavior: 'smooth' });
  });
  listen('search', 'submit', (event) => {
    event.preventDefault();
    void search(get('query').value);
  });
  listen('next', 'click', () => {
    const active = queue[current];
    if (active && audio.getAttribute('src')) {
      void sendEvent(active, 'skip', { skipReason: 'user', queuePosition: current });
    }
    void play(queue, current + 1);
  });
  listen('previous', 'click', () => void play(queue, current - 1));
  listen('audio', 'timeupdate', () => {
    const active = queue[current];
    if (!active || activeTrackMilestones.trackId !== active.id) return;
    if (!Number.isFinite(audio.duration) || audio.duration <= 0) return;
    const ratio = audio.currentTime / audio.duration;
    if (!activeTrackMilestones.m50 && ratio >= 0.5) {
      activeTrackMilestones.m50 = true;
      void sendEvent(active, 'milestone_50', { queuePosition: current });
    }
    if (!activeTrackMilestones.m90 && ratio >= 0.9) {
      activeTrackMilestones.m90 = true;
      void sendEvent(active, 'milestone_90', { queuePosition: current });
    }
  });
  listen('audio', 'ended', () => {
    const active = queue[current];
    if (active) void sendEvent(active, 'playback_completed', { queuePosition: current });
    void play(queue, current + 1);
  });
  listen('audio', 'error', () => {
    const active = queue[current];
    if (active && audio.getAttribute('src')) {
      void sendEvent(active, 'stream_error', { skipReason: 'stream_error', queuePosition: current });
    }
    if (audio.getAttribute('src')) get('play-status').textContent = 'The stream could not play. Select the track to retry.';
  });
  // Custom Spotify-style Player Bar + Full-Screen Now Playing Window
  function formatTime(sec) {
    if (!Number.isFinite(sec) || sec <= 0) return '0:00';
    const m = Math.floor(sec / 60);
    const s = Math.floor(sec % 60);
    return `${m}:${String(s).padStart(2, '0')}`;
  }

  function syncCustomPlayerUi() {
    const isPlaying = !audio.paused && !audio.ended;
    const icon = isPlaying ? '❚❚' : '▶';
    get('play-toggle').textContent = icon;
    get('full-play-toggle').textContent = icon;
    get('now-playing-modal')?.classList.toggle('is-playing', isPlaying);
    const active = queue[current];
    const titleText = active?.title || 'Nothing playing';
    const artistText = active?.artist || 'Pick a track to begin listening';
    get('full-title').textContent = titleText;
    get('full-artist').textContent = artistText;

    for (const coverId of ['player-cover', 'full-cover']) {
      const el = get(coverId);
      if (!el) continue;
      if (active?.artwork && /^https:\/\//i.test(active.artwork)) {
        if (el.dataset.src !== active.artwork) {
          el.dataset.src = active.artwork;
          el.replaceChildren();
          const img = document.createElement('img');
          img.src = active.artwork;
          img.alt = '';
          img.referrerPolicy = 'no-referrer';
          img.addEventListener('error', () => { el.textContent = '♪'; el.dataset.src = ''; }, { once: true });
          el.append(img);
        }
      } else {
        el.dataset.src = '';
        el.textContent = '♪';
      }
    }
  }

  function togglePlayPause() {
    if (!audio.getAttribute('src')) {
      if (queue.length) void play(queue, Math.max(0, current));
      return;
    }
    if (audio.paused) void audio.play().catch(() => {});
    else audio.pause();
  }

  function seekFromSlider(slider) {
    if (!Number.isFinite(audio.duration) || audio.duration <= 0) return;
    audio.currentTime = (Number(slider.value) / 1000) * audio.duration;
  }

  listen('play-toggle', 'click', togglePlayPause);
  listen('full-play-toggle', 'click', togglePlayPause);
  listen('seek-slider', 'input', () => seekFromSlider(get('seek-slider')));
  listen('full-seek-slider', 'input', () => seekFromSlider(get('full-seek-slider')));
  listen('volume-slider', 'input', () => {
    audio.volume = Number(get('volume-slider').value);
    audio.muted = audio.volume === 0;
    get('mute').textContent = audio.muted ? '🔇' : '🔊';
  });
  listen('open-full-player', 'click', () => {
    syncCustomPlayerUi();
    get('now-playing-modal').showModal();
  });
  listen('close-full-player', 'click', () => get('now-playing-modal').close());
  listen('full-shuffle', 'click', () => get('shuffle').click());
  listen('full-prev', 'click', () => get('previous').click());
  listen('full-next', 'click', () => get('next').click());
  listen('full-repeat', 'click', () => get('repeat').click());
  listen('audio', 'play', syncCustomPlayerUi);
  listen('audio', 'pause', syncCustomPlayerUi);
  listen('audio', 'timeupdate', () => {
    const dur = Number.isFinite(audio.duration) ? audio.duration : 0;
    const cur = Number.isFinite(audio.currentTime) ? audio.currentTime : 0;
    const val = dur > 0 ? Math.round((cur / dur) * 1000) : 0;
    get('time-current').textContent = formatTime(cur);
    get('time-duration').textContent = formatTime(dur);
    get('full-time-current').textContent = formatTime(cur);
    get('full-time-duration').textContent = formatTime(dur);
    get('seek-slider').value = String(val);
    get('full-seek-slider').value = String(val);
  });

  // W3-W7 state: shuffle, repeat, autoplay, sleep timer, lyrics, PWA SW
  let shuffleEnabled = false;
  let repeatMode = 'off'; // 'off' | 'all' | 'one'
  let autoplayEnabled = true;
  let sleepTimerHandle = null;
  let activeLyrics = [];
  let aiTracks = [];

  if (globalThis.navigator?.serviceWorker && globalThis.location?.protocol === 'https:') {
    globalThis.navigator.serviceWorker.register('/sw.js').catch(() => {});
  }

  function parseLrc(raw) {
    if (typeof raw !== 'string' || !raw.trim()) return [];
    const lines = [];
    const re = /\[(\d{1,3}):(\d{2})(?:\.(\d{1,3}))?\](.*)/;
    for (const row of raw.split(/\r?\n/)) {
      const m = re.exec(row);
      if (!m) continue;
      const text = (m[4] || '').trim();
      if (!text) continue;
      const sec = Number(m[1]) * 60 + Number(m[2]) + (m[3] ? Number(m[3].padEnd(3, '0').slice(0, 3)) / 1000 : 0);
      lines.push({ time: sec, text });
    }
    return lines.sort((a, b) => a.time - b.time);
  }

  async function loadLyrics(track) {
    const status = get('lyrics-status');
    const wrap = get('lyrics-lines');
    if (!status || !wrap) return;
    activeLyrics = [];
    wrap.replaceChildren();
    if (!track?.id) {
      status.textContent = 'Play a track to see lyrics.';
      return;
    }
    status.textContent = 'Loading lyrics…';
    try {
      const data = await api(`lyrics/${encodeURIComponent(track.id)}`);
      const lines = parseLrc(data.syncedLyrics);
      activeLyrics = lines;
      if (!lines.length) {
        status.textContent = 'Synced lyrics unavailable for this recording.';
        return;
      }
      status.textContent = '';
      for (const [idx, line] of lines.entries()) {
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'lyric-line';
        btn.dataset.idx = String(idx);
        btn.textContent = line.text;
        btn.addEventListener('click', () => {
          if (Number.isFinite(audio.duration)) audio.currentTime = line.time;
        });
        wrap.append(btn);
      }
    } catch {
      status.textContent = 'Lyrics unavailable for this recording.';
    }
  }

  function updateMediaSession(track) {
    if (!globalThis.navigator?.mediaSession || !track) return;
    try {
      navigator.mediaSession.metadata = new MediaMetadata({
        title: track.title,
        artist: track.artist,
        album: track.album || 'Qube',
        artwork: track.artwork ? [{ src: track.artwork }] : [],
      });
      navigator.mediaSession.setActionHandler('previoustrack', () => void playNext(-1));
      navigator.mediaSession.setActionHandler('nexttrack', () => void playNext(1));
      navigator.mediaSession.setActionHandler('play', () => void audio.play().catch(() => {}));
      navigator.mediaSession.setActionHandler('pause', () => audio.pause());
    } catch {}
  }

  async function playNext(delta = 1, fromEnded = false) {
    if (!queue.length) return;
    if (fromEnded && repeatMode === 'one') {
      audio.currentTime = 0;
      void audio.play().catch(() => {});
      return;
    }
    if (shuffleEnabled && queue.length > 1) {
      let nextIdx = current;
      while (nextIdx === current) nextIdx = Math.floor(Math.random() * queue.length);
      await play(queue, nextIdx);
      return;
    }
    const target = current + delta;
    if (target >= 0 && target < queue.length) {
      await play(queue, target);
      return;
    }
    if (repeatMode === 'all' && queue.length > 0) {
      await play(queue, delta >= 0 ? 0 : queue.length - 1);
      return;
    }
    if (fromEnded && autoplayEnabled && queue[current]?.id) {
      try {
        const radio = await api(`radio/${encodeURIComponent(queue[current].id)}?limit=8`);
        const extras = (radio.tracks || []).filter((t) => t.streamable && !queue.some((q) => q.id === t.id));
        if (extras.length) {
          const nextStart = queue.length;
          queue = [...queue, ...extras];
          await play(queue, nextStart);
        }
      } catch {}
    }
  }

  async function loadMixes() {
    const mixesEl = get('daily-mixes');
    const discoverEl = get('discover-tracks');
    if (mixesEl) {
      try {
        const data = await api('mixes/daily');
        mixesEl.replaceChildren();
        for (const mix of (data.mixes || []).slice(0, 4)) {
          const card = document.createElement('li');
          const cover = document.createElement('div');
          cover.className = 'cover';
          cover.textContent = '♫';
          const firstArt = mix.tracks?.[0]?.artwork;
          if (firstArt && /^https:\/\//i.test(firstArt)) {
            const img = document.createElement('img');
            img.src = firstArt;
            img.alt = '';
            cover.append(img);
          }
          const meta = document.createElement('div');
          const t = document.createElement('strong');
          t.textContent = mix.title;
          const s = document.createElement('small');
          s.textContent = mix.subtitle || `${mix.tracks?.length || 0} songs`;
          meta.append(t, s);
          card.append(cover, meta);
          if (mix.tracks?.length) addButton(card, 'Play Mix', () => void play(mix.tracks, 0));
          mixesEl.append(card);
        }
      } catch {}
    }
    if (discoverEl) {
      try {
        const data = await api('mixes/discover?limit=8');
        discoverEl.replaceChildren();
        const tracks = (data.tracks || []).filter((t) => t.streamable);
        for (const [index, track] of tracks.entries()) {
          const row = trackRow(track);
          addButton(row, 'Play', () => void play(tracks, index));
          addCloudLike(row, track);
          discoverEl.append(row);
        }
      } catch {}
    }
  }

  // Right panel tabs (Up Next / Lyrics)
  listen('panel-tab-queue', 'click', () => {
    get('panel-tab-queue').setAttribute('aria-pressed', 'true');
    get('panel-tab-lyrics').setAttribute('aria-pressed', 'false');
    get('panel-queue-wrap').hidden = false;
    get('panel-lyrics-wrap').hidden = true;
  });
  listen('panel-tab-lyrics', 'click', () => {
    get('panel-tab-queue').setAttribute('aria-pressed', 'false');
    get('panel-tab-lyrics').setAttribute('aria-pressed', 'true');
    get('panel-queue-wrap').hidden = true;
    get('panel-lyrics-wrap').hidden = false;
    void loadLyrics(queue[current]);
  });

  // Shuffle, Repeat, Autoplay, Mute, Speed, Sleep Timer
  listen('shuffle', 'click', () => {
    shuffleEnabled = !shuffleEnabled;
    get('shuffle').setAttribute('aria-pressed', String(shuffleEnabled));
  });
  listen('repeat', 'click', () => {
    repeatMode = repeatMode === 'off' ? 'all' : repeatMode === 'all' ? 'one' : 'off';
    const btn = get('repeat');
    btn.textContent = repeatMode === 'one' ? '↻1' : '↻';
    btn.setAttribute('aria-label', `Repeat ${repeatMode}`);
    btn.setAttribute('aria-pressed', String(repeatMode !== 'off'));
  });
  listen('autoplay', 'click', () => {
    autoplayEnabled = !autoplayEnabled;
    get('autoplay').setAttribute('aria-pressed', String(autoplayEnabled));
  });
  listen('mute', 'click', () => {
    audio.muted = !audio.muted;
    get('mute').textContent = audio.muted ? '🔇' : '🔊';
    get('mute').setAttribute('aria-pressed', String(audio.muted));
  });
  listen('speed', 'change', () => {
    audio.playbackRate = Number(get('speed').value) || 1;
  });
  listen('sleep-timer', 'change', () => {
    clearTimeout(sleepTimerHandle);
    const mins = Number(get('sleep-timer').value) || 0;
    if (mins > 0) {
      sleepTimerHandle = setTimeout(() => {
        audio.pause();
        get('sleep-timer').value = '0';
        get('play-status').textContent = 'Sleep timer paused playback.';
      }, mins * 60 * 1000);
    }
  });

  // Keyboard shortcuts (respecting inputs & dialogs)
  globalThis.addEventListener('keydown', (event) => {
    const tag = event.target?.tagName;
    if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || get('auth-screen')?.open) return;
    if (event.code === 'Space') {
      event.preventDefault();
      if (audio.paused) void audio.play().catch(() => {});
      else audio.pause();
    } else if (event.key === 'ArrowRight' && Number.isFinite(audio.duration)) {
      audio.currentTime = Math.min(audio.duration, audio.currentTime + 5);
    } else if (event.key === 'ArrowLeft') {
      audio.currentTime = Math.max(0, audio.currentTime - 5);
    } else if (event.key.toLowerCase() === 'm') {
      get('mute').click();
    }
  }, { signal: lifecycle.signal });

  // W4 Cloud queue sync & Settings panel
  listen('sync-save-queue', 'click', () => void libraryAction(async () => {
    if (!signedIn) { openAuth(); return; }
    const ids = queue.map((t) => t.id).filter(Boolean);
    if (!ids.length) { get('playlist-status').textContent = 'Queue is empty.'; return; }
    await api('queue', 'PUT', { trackIds: ids, currentIndex: Math.max(0, current) });
    get('playlist-status').textContent = 'Queue saved to cloud.';
  }, 'playlist-status'));
  listen('sync-load-queue', 'click', () => void libraryAction(async () => {
    if (!signedIn) { openAuth(); return; }
    const data = await api('queue');
    if (!data.tracks?.length) { get('playlist-status').textContent = 'No saved cloud queue.'; return; }
    await play(data.tracks, Math.max(0, data.currentIndex || 0));
  }, 'playlist-status'));

  const consentEl = get('consent-toggle');
  if (consentEl) {
    consentEl.checked = analyticsConsent;
    listen('consent-toggle', 'change', () => {
      analyticsConsent = consentEl.checked;
      try { globalThis.localStorage?.setItem(CONSENT_KEY, String(analyticsConsent)); } catch {}
      if (!analyticsConsent) {
        pendingEvents = [];
        get('settings-status').textContent = 'Event collection paused.';
      } else {
        get('settings-status').textContent = 'Event collection enabled.';
      }
    });
  }
  listen('delete-events', 'click', () => void libraryAction(async () => {
    pendingEvents = [];
    if (signedIn) await api('events', 'DELETE');
    get('settings-status').textContent = 'Listening events deleted.';
  }, 'settings-status'));
  listen('reset-personalization', 'click', () => void libraryAction(async () => {
    if (signedIn) await api('profile/reset', 'POST');
    get('settings-status').textContent = 'Personalization reset.';
  }, 'settings-status'));
  listen('export-library', 'click', () => {
    const payload = { exportedAt: new Date().toISOString(), cloud, queue };
    const blob = new Blob([JSON.stringify(payload, null, 2)], { type: 'application/json' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = 'qube-library-export.json';
    a.click();
    URL.revokeObjectURL(url);
    get('settings-status').textContent = 'Exported qube-library-export.json.';
  });
  listen('taste-form', 'submit', (event) => {
    event.preventDefault();
    if (!signedIn) { openAuth(); return; }
    const csv = (id) => get(id).value.split(',').map((s) => s.trim()).filter(Boolean);
    void libraryAction(async () => {
      await api('profile/preferences', 'PUT', {
        languages: csv('pref-languages'),
        genres: csv('pref-genres'),
        favoriteArtists: csv('pref-artists'),
        blockedArtists: csv('pref-blocked'),
      });
      get('settings-status').textContent = 'Taste preferences saved.';
      void loadMixes();
    }, 'settings-status');
  });

  // W6 AI Playlist Generator & Voice Search
  listen('ai-form', 'submit', (event) => {
    event.preventDefault();
    const prompt = get('ai-prompt').value.trim();
    if (!prompt) return;
    const status = get('ai-status');
    const list = get('ai-results');
    const playAll = get('ai-play-all');
    list.replaceChildren();
    playAll.hidden = true;
    status.textContent = 'Finding real catalog tracks…';
    void (async () => {
      try {
        const { tracks } = await api(`search?q=${encodeURIComponent(prompt)}`);
        aiTracks = (tracks || []).filter((t) => t.streamable).slice(0, 12);
        if (!aiTracks.length) {
          status.textContent = 'No playable matches for that vibe. Try naming an artist or genre.';
          return;
        }
        status.textContent = `Built ${aiTracks.length} playable tracks.`;
        playAll.hidden = false;
        for (const [idx, track] of aiTracks.entries()) {
          const row = trackRow(track);
          addButton(row, 'Play', () => void play(aiTracks, idx));
          addButton(row, 'Remove', () => {
            aiTracks = aiTracks.filter((_, i) => i !== idx);
            row.remove();
          });
          list.append(row);
        }
      } catch (err) {
        status.textContent = err.message;
      }
    })();
  });
  listen('ai-play-all', 'click', () => {
    if (aiTracks.length) void play(aiTracks, 0);
  });
  listen('voice-search', 'click', () => {
    const SR = globalThis.SpeechRecognition || globalThis.webkitSpeechRecognition;
    if (!SR) {
      get('catalog-status').textContent = 'Voice search is not supported in this browser.';
      showPanel('search');
      return;
    }
    const rec = new SR();
    rec.lang = 'en-US';
    rec.onresult = (e) => {
      const transcript = e.results?.[0]?.[0]?.transcript;
      if (transcript) {
        get('query').value = transcript;
        void search(transcript);
      }
    };
    rec.start();
  });

  void restoreAccount().then(() => {
    if (lifecycle.signal.aborted) return;
    void loadTrending();
    void loadMixes();
  });
  return () => {
    spotifyConnection?.abort();
    lifecycle.abort();
    searchVersion++;
    playVersion++;
    audio.pause();
    audio.removeAttribute('src');
    audio.load();
  };
}
