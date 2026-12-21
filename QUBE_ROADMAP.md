# Qube development roadmap

This roadmap draws on all 17 pages of *Spotify & YouTube Music Technical Reference and Visual Blueprint*. The implementation targets Qube’s existing Flutter app and its original visual identity.

## Current baseline

The code already includes Android and iOS branding, JioSaavn song search, a YouTube video player, an audio queue, background playback controls, likes, playlists, downloads, settings, lyrics, and a Home recommendation shelf. Recent changes added an artwork carousel, decorative playback waves, quality preferences, and auto-download on like. These features still need a combined verification pass on the current build.

The first release target is a reliable Android app. Qube’s Flutter and Riverpod code, Hive storage and existing player are the starting point. Album and artist pages, account sync, an authorized media backend and commercial launch are separate milestones.

## Phase 0 — Verify the current build

See PDF pages 4, 7, 8, 14 and 15.

- [ ] Build and install the current branch on Pixel 8. Verify both a clean install and an update with a populated Library.
- [ ] Check Songs search with specific titles and artists, plus an empty result, a slow connection and a provider failure. Check YouTube video search and playback separately.
- [ ] Play a song from each entry point. Verify seek, next and previous, shuffle, repeat, lock-screen controls, and audio interruptions such as a phone call or headphones disconnecting.
- [ ] Verify manual download, automatic download after liking while online, duplicate prevention, cancel and retry, and playback of downloaded songs in airplane mode after reopening the app.
- [ ] Check that Liked Songs opens its screen, gestures work and the settings persist across restarts. Record search latency, tap-to-audio time, buffering and UI frame timing on the device.

**Done when** the core flows pass on Pixel 8 and remaining failures have a reproducible case, an owner and a clear priority.

## Phase 1 — Fix playback and offline reliability

See PDF pages 4, 7, 8, 14 and 15.

- [ ] Resolve the Phase 0 failures in player state transitions, rapid track switching, stale requests, source errors and delivery timeouts. Keep queue selection and lock-screen metadata in sync.
- [ ] Persist the current track, queue, playback position and selected modes. Restore the session paused after a cold launch.
- [ ] Make streaming and download quality use the closest compatible source offered by the provider. Show the available quality and test that changing it affects the next stream or new download.
- [ ] Finish offline file and storage management. Keep files private, recover interrupted transfers, surface storage failures, and provide a way to remove downloads. Apply availability and expiry rules where the catalog requires them.
- [ ] Add a sleep timer with a visible end time. Verify it pauses playback without clearing the queue.

**Done when** a user can go from song search to playback to download to offline playback across an app restart. A failed track leaves the queue usable and shows a recovery action.

## Phase 2 — Finish the Qube screens and gestures

See PDF pages 5, 10 and 15.

- [ ] Polish the Home shelves, Search, Library, Playlist, Artist and Album pages. Keep actions connected to real catalog data and show practical loading, empty and retry states.
- [ ] Keep one persistent mini-player across navigation. Add a shared artwork transition when expanding it and a drag-to-minimize gesture that works without interrupting playback.
- [ ] Finish the artwork carousel with live next and previous previews. Verify horizontal swipes, vertical dismissal, seek-bar scrubbing and lyrics scrolling can coexist.
- [ ] Add cached artwork-derived colors, a subtle edge glow, play and like animations, and queue reorder feedback. Keep the decorative waveform lightweight and honor reduced motion.
- [ ] Check contrast, tap targets, text scaling and small-screen layout. Profile playback motion and long lists on Pixel 8.

**Starting animation timings** from the PDF are 350 ms for player expansion, 250 ms for page transitions, 150 ms for the play icon, 300 ms for the like spring and artwork crossfade, 600 ms for the background gradient, 350 ms for sheets, 250 ms for lyric scrolling, 1,200 ms for a shimmer cycle, and 200 ms for queue reorder. Tune these on the device.

**Done when** Home, Search, Library and Now Playing preserve playback while navigating. Gesture conflicts and measured UI jank are addressed on the release device.

## Phase 3 — Improve discovery, search and lyrics

See PDF pages 3, 6, 13 and 16.

- [ ] Build the **For you** shelf from likes, recent plays and artist affinity. Add starter selections for new listeners, a freshness boost, artist diversity and duplicate filtering. Reuse the same candidate logic for autoplay and smart mixes.
- [ ] Store the last successful recommendation shelf and refresh it on app launch or return. In Offline Mode, surface playable saved tracks.
- [ ] Track consented playback signals such as play, completion, skip, repeat and like. Start with simple scoring and measure completion, skips and diversity before introducing model training.
- [ ] Improve search normalization, previous-query suggestions, debounce and stale-request cancellation. Group songs, artists, albums and playlists where catalog metadata supports it. Add typo tolerance and full-text indexing when Qube controls a searchable catalog.
- [ ] Improve lyric matching and sync against the playback clock. Verify seeking, pause, buffering, auto-scroll and tap-to-seek. Enable word highlighting for lyrics that carry word timestamps.

**Done when** fresh installs receive usable recommendations, returning users receive more relevant mixes, rapid typing only shows the latest query’s results, and lyrics stay aligned after a seek.

## Phase 4 — Add accounts and an authorized media backend

See PDF pages 2, 4, 7, 8, 11, 12, 14 and 17.

- [ ] Confirm which provider and catalog permit Qube’s intended full-track streaming, offline downloads and territories. Define what the app can play, store and cache before shipping media from that catalog.
- [ ] Build a modular backend for authentication, catalog, playlists, likes, listening history and entitlements. Start with PostgreSQL and an API. Apply scoped access, rate limits and secret management. Use OAuth with PKCE where an integration requires it.
- [ ] Deliver authorized audio from object storage and a CDN. Add signed access and use FFmpeg to prepare media variants. Introduce HLS or DASH when adaptive playback is needed and the device checks pass.
- [ ] Add sync for likes and playlists, plus conflict handling around offline edits and account changes. Add playback-session handoff between devices using WebSocket only after the account state is stable.
- [ ] Keep optional Spotify account integration and YouTube video playback within the capabilities and access granted by each provider.

**Done when** two test accounts isolate their data, permitted media plays through the configured delivery path, and offline eligibility and session sync work across devices.

## Phase 5 — Add advanced audio and personalization

See PDF pages 3–7 and 13–16.

- [ ] Add gapless playback and crossfade for sources that support preloading and overlap. Test transitions across network and offline files and preserve the playback clock.
- [ ] Add an equalizer and loudness normalization for audio Qube is allowed to process. Apply and bypass the effects safely, with a usable default preset.
- [ ] Add a real audio-reactive FFT visualizer when the playback pipeline exposes authorized PCM samples. Keep the lightweight playback animation for other sources.
- [ ] Evaluate smart downloads, voice search and audio identification as individual features. Each needs permission handling, an observable result and a clear off switch where relevant.
- [ ] Consider embeddings, nearest-neighbor retrieval and collaborative ranking after sufficient listening events exist. Compare against the simple recommendation baseline using Recall@K, NDCG, completion, skip rate and diversity.

**Done when** each enabled feature passes device and provider checks. Keep advanced features gated by the available audio and data.

## Phase 6 — Prepare the public release

See PDF pages 7–9, 11 and 17.

- [ ] Add automated regression coverage for player state, library persistence, offline storage and API error handling. Run device release checks for Android first, then verify iOS before targeting it.
- [ ] Establish app and backend monitoring for startup latency, rebuffering, API errors, cache effectiveness and crashes. Add backups and a release rollback plan.
- [ ] Complete privacy, catalog-rights and store release checks. Add plans, billing, royalty reporting, fraud controls and DRM where the launch model or catalog requires them.
- [ ] Add Redis, vector indexes, event queues and infrastructure such as Kafka or Kubernetes when measured load or feature requirements justify them.

**Done when** the release candidate passes the device checklist, the applicable catalog and distribution requirements are confirmed, and production issues have a response and rollback path.

## Execution order

**Start with Phases 0 and 1.** Make search, audio and downloads reliable before adding more player effects. Phases 2 and 3 form the Qube experience milestone. Phases 4–6 turn it into a service ready for accounts, broader media features and public release.
