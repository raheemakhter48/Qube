# Qube

Qube is a Flutter music app. The agreed feature is **YouTube Music playlist import → Saavn recording match → audio-only playback**. YouTube Music supplies playlist order and song metadata. Saavn supplies playable audio when the same recording is available.

This README is the work plan. Existing Flutter player, Library, downloads and NestJS/PostgreSQL backend code are the starting point. The full 24-page blueprint is in [Qube_Visual_Blueprint_Phases_and_Backend.pdf](Qube_Visual_Blueprint_Phases_and_Backend.pdf). Backend setup is in [backend/README.md](backend/README.md).

## Phase 0 — Verify both sources

- [ ] Pick a public YouTube Music playlist and a small set of Pakistani, Punjabi, Bollywood and English recordings.
- [ ] Confirm playlist metadata can be fetched and Saavn can resolve and play the sample recordings on Pixel 8.
- [ ] Record provider failures, missing tracks, and variant differences before wiring both sources together.

**Complete when** one known playlist entry is identified on both sources and its Saavn audio plays on the phone.

## Phase 1 — Import YouTube Music playlists

**Implemented in source.** Open Library and tap the playlist-import icon, then paste a public YouTube Music playlist link. Device validation is still pending.

- [ ] Add a playlist-link field in Qube and connect it to the backend import flow. Start with public playlists. Keep any unofficial metadata adapter isolated so it can be replaced.
- [ ] Read every page of the playlist. Preserve title, artist, duration, artwork, playlist order and deliberate duplicate entries. Store YouTube and Saavn IDs independently.
- [ ] Show import progress, retry and actionable states for invalid links, private playlists and unavailable entries. Re-importing the same playlist should update its copy without creating another playlist.

**Complete when** an imported playlist opens in Library with the original order and the correct entry count.

## Phase 2 — Match the right Saavn recording

- [ ] Search Saavn by title and artist. Prefer an exact ISRC where both providers supply one. Otherwise score title, artist, duration, and available album or release year.
- [ ] Distinguish studio, live, remix, cover and other versions. Leave ambiguous entries unmatched and offer manual selection where there are credible candidates.
- [ ] Save the selected Saavn ID and matching status. Resolve a fresh stream URL at playback time.

**Complete when** known originals match, lookalike versions are rejected, and unavailable entries display a clear status.

## Phase 3 — Play the imported queue

- [ ] Open imported playlists without autoplay. On tap or Play All, send matched Saavn tracks to the existing audio engine.
- [ ] Verify play/pause, seek, previous/next, swipe, shuffle, repeat and background controls. Preserve playlist order while skipping unavailable entries during continuous playback.
- [ ] Show separate states for no match, a stream that failed, and a temporary provider outage. Allow retry without losing the queue.

**Complete when** an imported playlist plays through Saavn on Pixel 8 and unavailable tracks never trigger a different recording.

## Phase 4 — Finish Library, quality and offline playback

- [ ] Preserve likes and downloaded files across re-import and app restart. Keep manual downloads and online auto-download on like for tracks the provider permits Qube to save.
- [ ] Apply stream quality and download quality separately. Confirm changing download quality affects new files only.
- [ ] Verify offline playback of downloaded tracks and clear states for imported tracks that are not saved.

**Complete when** a permitted download still plays in airplane mode after restarting Qube.

## Phase 5 — Add discovery and sync after the core flow

- [ ] Use eligible playlist and listening data to populate For You, Recently Played and recommendations. Apply the same recording-matching rules to any recommendation that enters the audio queue.
- [ ] Add user-authorized private playlist import only after the account access flow is configured. Add Cloud Library sync without overwriting local likes or downloads.
- [ ] Polish import progress, album and artist navigation, mini-player transitions and accessibility after measuring playback and scrolling on the phone.

**Complete when** discovery only offers playable audio where availability is confirmed, and linked accounts and local libraries behave predictably.

## Phase 6 — Release checks

- [ ] Verify provider permissions for playlist metadata, full-track playback and offline saving before distribution. Check device builds, slow networks, expired streams, large playlists and upgrades with a populated Library.
- [ ] Add regression checks for matching, repeated imports, queue order and offline playback. Track provider errors and tap-to-audio latency.

**Complete when** import, match, play and permitted offline playback pass on the release build, with the provider and distribution requirements confirmed.

**First milestone:** Import one public YouTube Music playlist, match a known song on Saavn and play it in Qube. Then expand coverage phase by phase.
