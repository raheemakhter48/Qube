import { BadRequestException, ServiceUnavailableException } from '@nestjs/common';

type Entry = {
  title: string;
  artist: string;
  album?: string;
  artwork?: string;
  durationSeconds?: number;
  isrc?: string;
  unavailable?: boolean;
  providerIds?: { youtube?: string; spotify?: string };
};

const unavailable = (): Entry => ({
  title: 'Unavailable track', artist: 'Source playlist', unavailable: true,
});

function record(value: unknown): Record<string, unknown> {
  return value && typeof value === 'object' ? value as Record<string, unknown> : {};
}

function string(value: unknown): string {
  return typeof value === 'string' ? value.trim() : '';
}

function durationSeconds(value: unknown): number | undefined {
  const parts = /^PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$/.exec(string(value));
  if (!parts) return undefined;
  return (Number(parts[1] ?? 0) * 3600 + Number(parts[2] ?? 0) * 60 + Number(parts[3] ?? 0)) || undefined;
}

async function fetchPage(url: URL, provider: string, signal: AbortSignal, token?: string) {
  let response: Response;
  try {
    response = await fetch(url, {
      signal, redirect: 'error',
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    });
  } catch {
    throw new ServiceUnavailableException(`${provider} playlist request timed out or could not connect. Try again.`);
  }
  if ([400, 401, 403, 404].includes(response.status)) {
    throw new BadRequestException(`${provider} could not read this playlist. Check the link, access, and provider credentials.`);
  }
  if (!response.ok) throw new ServiceUnavailableException(`${provider} returned an error. Try again later.`);
  try {
    return record(await response.json());
  } catch {
    throw new ServiceUnavailableException(`${provider} returned an invalid playlist response.`);
  }
}

export async function readPlaylistLink(link: string, accessToken: unknown) {
  let url: URL;
  try {
    url = new URL(link);
  } catch {
    throw new BadRequestException('Paste a full Spotify or YouTube Music playlist link.');
  }
  const signal = AbortSignal.timeout(55_000);
  const tracks: Entry[] = [];
  if (url.protocol === 'https:' && !url.username && !url.password &&
      ['music.youtube.com', 'www.youtube.com', 'youtube.com', 'm.youtube.com'].includes(url.hostname)) {
    const id = url.searchParams.get('list') ?? '';
    if (!/^[A-Za-z0-9_-]{10,100}$/.test(id) || id.startsWith('RD')) {
      throw new BadRequestException('Paste a saved YouTube Music playlist link.');
    }
    const key = process.env.YOUTUBE_DATA_API_KEY;
    if (!key) throw new ServiceUnavailableException('Set YOUTUBE_DATA_API_KEY on the Qube backend.');
    const endpoint = (path: string, params: Record<string, string>) =>
      new URL(`https://www.googleapis.com/youtube/v3/${path}?${new URLSearchParams({ ...params, key })}`);
    const info = await fetchPage(endpoint('playlists', { id, part: 'snippet,contentDetails' }), 'YouTube', signal);
    const playlist = Array.isArray(info.items) ? record(info.items[0]) : {};
    const name = string(record(playlist.snippet).title);
    if (!name) throw new BadRequestException('This YouTube playlist is missing or private.');
    const expected = record(playlist.contentDetails).itemCount;
    if (typeof expected !== 'number') throw new ServiceUnavailableException('YouTube did not return a playlist entry count.');
    const pageTokens = new Set<string>();
    let pageToken = '';
    do {
      const page = await fetchPage(endpoint('playlistItems', {
        playlistId: id, part: 'snippet', maxResults: '50', pageToken,
      }), 'YouTube', signal);
      if (!Array.isArray(page.items)) throw new ServiceUnavailableException('YouTube returned an incomplete playlist.');
      const entries = page.items.map((item) => record(record(item).snippet));
      const videoIds = [...new Set(entries
        .map((entry) => string(record(entry.resourceId).videoId))
        .filter((id) => /^[A-Za-z0-9_-]{11}$/.test(id)))];
      const videos = new Map<string, number | undefined>();
      if (videoIds.length) {
        const response = await fetchPage(endpoint('videos', {
          id: videoIds.join(','), part: 'contentDetails',
        }), 'YouTube', signal);
        if (!Array.isArray(response.items)) throw new ServiceUnavailableException('YouTube did not return recording durations.');
        for (const item of response.items) {
          const video = record(item);
          videos.set(string(video.id), durationSeconds(record(video.contentDetails).duration));
        }
      }
      for (const snippet of entries) {
        const videoId = string(record(snippet.resourceId).videoId);
        const title = string(snippet.title);
        const artist = string(snippet.videoOwnerChannelTitle).replace(/\s+-\s+Topic$/i, '');
        if (!title || !artist || !videos.has(videoId)) {
          tracks.push(unavailable());
          continue;
        }
        const thumbnails = record(snippet.thumbnails);
        tracks.push({
          title, artist,
          artwork: string(record(thumbnails.high ?? thumbnails.medium).url),
          durationSeconds: videos.get(videoId),
          providerIds: { youtube: videoId },
        });
      }
      pageToken = string(page.nextPageToken);
      if (tracks.length > expected || (pageToken && !page.items.length)) {
        throw new ServiceUnavailableException('YouTube returned an incomplete playlist.');
      }
      if (pageToken && pageTokens.has(pageToken)) throw new ServiceUnavailableException('YouTube repeated a playlist page.');
      pageTokens.add(pageToken);
    } while (pageToken);
    if (expected !== tracks.length) {
      throw new ServiceUnavailableException('YouTube playlist changed or returned an incomplete list. Retry the import.');
    }
    return { name, tracks, sourceKey: `youtube-link:${id}` };
  }

  const id = /^\/(?:intl-[a-z]{2}\/)?playlist\/([A-Za-z0-9]{22})\/?$/i.exec(url.pathname)?.[1];
  if (url.protocol !== 'https:' || url.host !== 'open.spotify.com' || url.username || url.password || !id) {
    throw new BadRequestException('Paste a Spotify or YouTube Music playlist link.');
  }
  const token = string(accessToken);
  if (!/^[A-Za-z0-9._~+/-]{16,2048}={0,2}$/.test(token)) {
    throw new BadRequestException('Enter an authorized Spotify access token for this playlist.');
  }
  const base = `https://api.spotify.com/v1/playlists/${id}`;
  const info = await fetchPage(new URL(`${base}?fields=name,snapshot_id`), 'Spotify', signal, token);
  const name = string(info.name);
  if (!name) throw new BadRequestException('Spotify did not return a playlist name.');
  let total: unknown;
  let hasNext: boolean;
  do {
    const page = await fetchPage(new URL(`${base}/items?limit=50&offset=${tracks.length}`), 'Spotify', signal, token);
    total ??= page.total;
    if (!Array.isArray(page.items) || total !== page.total || (page.next && !page.items.length)) {
      throw new ServiceUnavailableException('Spotify playlist changed or returned an incomplete list. Retry the import.');
    }
    for (const row of page.items) {
      const item = record(row);
      const track = record(item.item ?? item.track);
      const title = string(track.name);
      const artist = Array.isArray(track.artists)
        ? track.artists.map((value) => string(record(value).name)).filter(Boolean).join(', ')
        : '';
      if (!title || !artist || (track.type && track.type !== 'track')) {
        tracks.push(unavailable());
        continue;
      }
      const album = record(track.album);
      const trackId = string(track.id);
      tracks.push({
        title, artist, album: string(album.name),
        durationSeconds: typeof track.duration_ms === 'number' ? track.duration_ms / 1000 : undefined,
        isrc: string(record(track.external_ids).isrc),
        providerIds: /^[A-Za-z0-9]{22}$/.test(trackId) ? { spotify: trackId } : undefined,
      });
    }
    hasNext = Boolean(page.next);
    if (typeof total !== 'number' || tracks.length > total || (hasNext && tracks.length === total)) {
      throw new ServiceUnavailableException('Spotify returned an inconsistent playlist entry count.');
    }
  } while (hasNext);
  const latest = await fetchPage(new URL(`${base}?fields=snapshot_id`), 'Spotify', signal, token);
  if (total !== tracks.length || !info.snapshot_id || latest.snapshot_id !== info.snapshot_id) {
    throw new ServiceUnavailableException('Spotify playlist changed or returned an incomplete list. Retry the import.');
  }
  return { name, tracks, sourceKey: `spotify-link:${id}` };
}
