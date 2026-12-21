# Qube backend

The Flutter app can stream independent music through its **Audius** search tab before a Qube server is configured. A configured Qube server supplies the **Songs** catalog, recommendations, artist and album pages, and Cloud Library. Existing local likes and playlists remain usable on-device.

## Setup and mobile connection

1. Create a PostgreSQL database and a role with permission to create tables in it.
2. In `backend`, copy `.env.example` to `.env` and set `DATABASE_URL`. Store provider keys and database credentials on the server.
3. With Node.js 22.12 or later, use `npm install`, `npm run build` and `npm start`. The server creates its tables when it starts. `GET /api/health` is the startup check, and `npm test` runs the matching tests.
4. Android debug builds default to `http://10.0.2.2:3000`, the emulator address for the local backend. Start the backend, then run the app normally. For debug on a physical phone, set `--dart-define=QUBE_API_BASE_URL=http://<computer-lan-ip>:3000` and configure the backend to listen on that LAN interface. For release builds, provide the HTTPS address as `--dart-define=QUBE_API_BASE_URL=https://your-qube-server.example`.

The backend listens on `127.0.0.1:3000` by default. Before public launch, set up trusted proxy handling, distributed rate limits, database backups and account verification and recovery. The mobile app holds the bearer session in memory for the current app process. Sign out revokes the token when the server is reachable.

## GitHub Actions deployment to Oracle

The [backend workflow](../.github/workflows/backend-deploy.yml) tests pull requests. Backend changes pushed to `main` build on a GitHub Linux x64 runner and deploy the tested build and runtime dependencies to the Oracle VM. The Oracle service hosts the API and matching worker. Deployments check local health and restore the previous release if startup fails. Database migrations must remain compatible with the previous release for rollback.

### One-time Oracle setup

The workflow uses the existing `ubuntu` user's `qube-backend` systemd service, `~/apps/qube-backend/.env`, and Node in `~/.local/qube-node/bin/node`. Keep the existing backend files in place so the first deployment has a working rollback target. On Oracle, run:

```bash
cd "$HOME/apps/qube-backend"
test -s dist/main.js && test -r .env
ln -sT -- . current
mkdir -p "$HOME/.config/systemd/user/qube-backend.service.d"
cat > "$HOME/.config/systemd/user/qube-backend.service.d/releases.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=%h/.local/qube-node/bin/node --env-file=%h/apps/qube-backend/.env %h/apps/qube-backend/current/dist/main.js
EOF
systemctl --user daemon-reload
systemctl --user restart qube-backend
curl --fail --retry 10 --retry-connrefused --retry-delay 2 http://127.0.0.1:3000/api/health
loginctl show-user ubuntu -p Linger
```

Keep the existing `WorkingDirectory`, port, and loopback binding. If linger is disabled, enable it with `sudo loginctl enable-linger ubuntu` so the service can run independently of SSH logins. The runner must be able to reach Oracle SSH on TCP 22. Keep the backend environment and provider credentials on Oracle.

### GitHub environment

1. Make a dedicated SSH deployment key on your PC with `ssh-keygen -t ed25519 -f "$env:USERPROFILE\.ssh\qube-actions"`. The workflow expects this automation key without a passphrase. Append its public `.pub` line to the Oracle user's `~/.ssh/authorized_keys`, with `restrict` before the key. Keep existing entries.
2. In the repository, open **Settings → Environments → production**. Create environment variables `ORACLE_HOST` with the VM's public IP or hostname and `ORACLE_USER=ubuntu`.
3. Add environment secret `ORACLE_SSH_KEY` containing the full dedicated private key. For `ORACLE_KNOWN_HOSTS`, copy the VM's public host key from the existing trusted SSH session using `cat /etc/ssh/ssh_host_ed25519_key.pub`. Enter a known-hosts line containing the same host as `ORACLE_HOST`, followed by the public key type and key, for example `137.23.40.141 ssh-ed25519 AAAA...`.
4. Commit the workflow and deploy script, and push to `main`. For a repeat deploy without a code change, open **Actions → Qube backend → Run workflow** and select `main`.

The workflow checks `http://127.0.0.1:3000/api/health` on Oracle. Check the public HTTPS health endpoint and the Vercel web player separately after the first deploy. The deploy switches `~/apps/qube-backend/current` and preserves the existing `.env`, Nginx configuration, and Supabase connection.

## Web player and encrypted liked songs

The Next.js web player runs separately from the API. Build and start the API from `backend/` as above. In a second terminal, go to `frontend/`, run `npm install` and `npm run dev`, then open `http://127.0.0.1:8080/`. The dev player uses `http://127.0.0.1:3000` by default.

For deployment, host `frontend/` on a trusted HTTPS Next.js host. Set `QUBE_API_ORIGIN` to the backend's HTTPS origin for the Next.js server. The browser calls the same-origin Next.js API and keeps its Qube login in an HttpOnly cookie until backend expiry or sign-out. Use the same browser address on subsequent visits. The separate encrypted CSV library locks on refresh and can be reopened with its passphrase.

Build Flutter with the same API origin and `--dart-define=QUBE_WEB_PLAYER_URL=https://player.example.com/`. **Settings → Cloud library → Open Qube web player** opens the site externally. Sign in with the same Qube account on either client. The browser keeps its own session and unlocks the web-only CSV library with its separate passphrase.

The Flutter app opens on Qube sign-in and unlocks the player after authentication. The current mobile session is held in memory. Sign out from **Settings → Qube account**. The player clears the previous queue on switching accounts. Local likes, playlists, downloads, listening history, search history and preferences are stored by account ID. Cloud likes, playlists and catalog playback history are available under **Cloud library**. Use **Import previous device library** to explicitly bring pre-account data into the current account’s local library, then **Upload device library** to publish likes and playlists. Uploading the same local playlist updates its cloud copy. Web search results can be liked and the current queue can be saved as a cloud playlist. Open or refresh **Cloud library** on the app to see those changes. Locally downloaded audio stays on its original device. Cloud tracks stream where the Qube catalog has an eligible recording.

Sign in or create a Qube account. In **Library → Import liked songs CSV**, set or enter your separate library passphrase, then select **Choose CSV file**. Use a UTF-8, comma-separated file with track title and artist headers (for example, `Track Name,Artist Name(s)`). CSV files can be up to 5 MB. The encrypted library holds roughly 180 KB of track data. To play an imported song, select **Find match**, check the results, and **Link recording**. Availability depends on Audius and the configured licensed catalog.

Select **Add to app** in that section to publish imported recording metadata and any linked catalog IDs to your Qube Cloud Library. The original CSV and passphrase stay in the browser. In Flutter, sign in with the same account and open **Library → Imported**. Tap a song to find its recording or use **Match songs** to queue the whole list on the backend. The worker searches Saavn, saves results in PostgreSQL and retries temporary errors. It continues while the backend is running even if Flutter closes. **Library → Matching** shows progress and matched songs. Ambiguous songs stay in Imported for review. Like and download individual recordings from the track menu. Liking from this category does not auto-download.

To import a full playlist by link, sign in on web and open **Library → Cloud library → Import playlist**. For public YouTube Music playlists, enable YouTube Data API v3 and configure `YOUTUBE_DATA_API_KEY` in the backend environment. For Spotify, set the public `NEXT_PUBLIC_SPOTIFY_CLIENT_ID` in `frontend/.env.local` and register `http://127.0.0.1:8080/spotify/callback` in the Spotify Developer Dashboard. Open Qube through `http://127.0.0.1:8080/`, paste a Spotify link, and select **Connect Spotify**. For deployments, register the frontend’s HTTPS origin with the same `/spotify/callback` path. Spotify authorization uses read-only playlist scopes and PKCE. The access token stays in the current browser tab’s memory and is sent to the API for imports. Reconnect after expiry or after a browser refresh.

Provider visibility and access rules apply. The importer reads all pages, preserves order and duplicates, and updates the existing cloud playlist when you import the same link again. Source entries that cannot be read are displayed as unavailable. Playback resolves a matching Qube recording on demand. The matching audio catalog determines availability.

The browser parses CSV locally. It derives a key using PBKDF2-SHA-256 and encrypts the library with AES-256-GCM. PostgreSQL stores the encrypted envelope and a revision per account. Sign in on another browser and enter the same passphrase to unlock it. Keep a copy of the original CSV and the passphrase. Account credentials cannot recover the library passphrase.

The private web library uses `GET /api/web-vault` and `PUT /api/web-vault`. **Find match** sends the selected title and artist to catalog search. Playback requests include the linked track ID. The encryption covers saved web library contents, and the web client must be served from a trusted Qube deployment. Flutter Cloud Library uses its existing account endpoints.

## Feature sources

| Feature | Current implementation |
| --- | --- |
| Home and recommendations | Qube uses liked and recently played artists, trending tracks and optional Last.fm similar-artist lookup configured with LASTFM_API_KEY. |
| Search and trending | Qube catalog with configured licensed recordings and Audius. The existing provider remains available when the server is unconfigured. |
| Artwork, artist and album details | Audius metadata and the approved images and album details supplied with licensed catalog records. |
| Extra metadata lookup | MusicBrainz through `/api/metadata/recordings` when `MUSICBRAINZ_CONTACT` is configured. |
| User library | Hive for local data and PostgreSQL for signed-in cloud likes, recent plays, saved queue and imported playlists. |
| Playlist transfer | User-provided playlist JSON containing recording metadata. Cloud Library imports this into the account and saves a local copy. |
| Audio and quality | Publicly streamable Audius recordings or audio variants configured in the licensed catalog. Audius exposes one streaming variant here. |
| Videos | Existing YouTube video screen. |
| Timed lyrics | Configured lyrics service for Qube catalog tracks and the existing LRCLIB path for legacy tracks. |
| Animations and waveform | Existing Flutter interface. |

## Licensed catalog

Set `LICENSED_CATALOG_PATH` to a JSON array of recordings Qube has permission to deliver to users. Use stable IDs and HTTPS media URLs appropriate for the approved access model. The development server exposes configured catalog playback references to clients. Territorial and subscription entitlements belong in the release implementation.

```json
[
  {
    "id": "example-recording",
    "title": "Example Recording",
    "artist": "Example Artist",
    "album": "Example Album",
    "durationSeconds": 180,
    "downloadable": false,
    "sources": [
      {
        "url": "https://media.example.com/example-recording-160.m4a",
        "kbps": 160,
        "extension": "m4a"
      }
    ]
  }
]
```

The catalog flag controls download availability. Audius is streaming-only in this version. An imported title carries metadata. Playback resolves an eligible version by ISRC, or uses title, artist, duration and available album or year. Ambiguous matches are declined.

## HTTP endpoints

| Catalog and playback | Signed-in library |
| --- | --- |
| `GET /api/home`, `/api/trending`, `/api/search?q=`, `/api/recommendations` | `GET /api/library`, `POST /api/likes`, `POST /api/history` |
| `GET /api/tracks/:id`, `/api/artists/:id`, `/api/albums/:id`, `/api/lyrics/:id` | `GET /api/queue`, `PUT /api/queue`, `POST /api/library/import` |
| `POST /api/playback/resolve`, `GET /api/playback/:id` | `POST /api/auth/logout` |

`POST /api/auth/register` and `POST /api/auth/login` issue bearer tokens. Send the token on account routes and when accessing private imports. A playlist import expects `{"name":"My playlist","tracks":[{"title":"Song","artist":"Artist","durationSeconds":180}]}`. The signed-in listener can save and restore a queue of Qube catalog tracks.

## Remaining provider and launch work

Apple MusicKit requires the app's Apple developer configuration, subscriber authorization and a dedicated native playback integration. MusicAPI transfers still require a provider account and integration. JSON playlist import is available in this version. Last.fm enrichment sends only an artist name when its key is configured. Spotify-integrated discovery and cross-provider playback require appropriate permission. Automatic sync for existing local playlists, release licenses, subscriptions and production hosting remain separate.

Actual full-track availability depends on Audius and the licensed catalog supplied for Qube. An imported title can remain visible when no eligible recording is available.

Developer references — [Audius API](https://docs.audius.co/api/), [MusicBrainz API](https://musicbrainz.org/doc/MusicBrainz_API), [Last.fm similar artists](https://www.last.fm/api/show/artist.getSimilar), [Apple MusicKit](https://developer.apple.com/musickit/), [Spotify Developer Policy](https://developer.spotify.com/policy).
