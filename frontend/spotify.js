const clientId = process.env.NEXT_PUBLIC_SPOTIFY_CLIENT_ID;
const accountOrigin = 'https://accounts.spotify.com';

function base64url(bytes) {
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function spotifyCallbackChannel(state) {
  return `qube-spotify-${state}`;
}

export async function connectSpotify(signal) {
  if (!clientId || !/^[a-f0-9]{32}$/i.test(clientId)) {
    throw new Error('Set NEXT_PUBLIC_SPOTIFY_CLIENT_ID in the Qube Web environment and restart it.');
  }
  if (!globalThis.crypto?.subtle || (location.protocol !== 'https:' && location.hostname !== '127.0.0.1')) {
    throw new Error('Open Qube at http://127.0.0.1:8080 locally or use your HTTPS web address.');
  }

  const redirect = new URL('/spotify/callback', location.origin);
  const state = base64url(crypto.getRandomValues(new Uint8Array(32)));
  const verifier = base64url(crypto.getRandomValues(new Uint8Array(64)));
  const popup = window.open('about:blank', '_blank', 'popup,width=540,height=730');
  if (!popup) throw new Error('Allow pop-ups for Qube, then select Connect Spotify again.');
  popup.opener = null;

  try {
    const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier));
    signal.throwIfAborted();
    const authorize = new URL('/authorize', accountOrigin);
    authorize.search = new URLSearchParams({
      response_type: 'code', client_id: clientId, state, redirect_uri: redirect.href,
      code_challenge_method: 'S256', code_challenge: base64url(new Uint8Array(hash)),
      scope: 'playlist-read-private playlist-read-collaborative',
    }).toString();

    const code = await new Promise((resolve, reject) => {
      const channel = new BroadcastChannel(spotifyCallbackChannel(state));
      const finish = (error, code) => {
        clearTimeout(timer);
        signal.removeEventListener('abort', cancel);
        channel.close();
        if (error) reject(error);
        else resolve(code);
      };
      const cancel = () => finish(new Error('Spotify connection cancelled.'));
      const timer = setTimeout(() => finish(new Error(
        'Spotify connection timed out. Check that the callback URL is saved in Spotify’s dashboard.',
      )), 120_000);
      signal.addEventListener('abort', cancel, { once: true });
      channel.onmessage = ({ data }) => {
        if (data?.state !== state) return;
        if (data.error || typeof data.code !== 'string' || !data.code) {
          finish(new Error('Spotify did not authorize playlist access.'));
        } else {
          finish(null, data.code);
        }
      };
      try {
        popup.location.replace(authorize.href);
      } catch {
        finish(new Error('Could not open Spotify authorization. Try connecting again.'));
      }
    });

    const response = await fetch(new URL('/api/token', accountOrigin), {
      method: 'POST',
      body: new URLSearchParams({
        client_id: clientId, grant_type: 'authorization_code', code,
        redirect_uri: redirect.href, code_verifier: verifier,
      }),
      signal, cache: 'no-store', redirect: 'error',
    });
    const result = await response.json();
    if (!response.ok || typeof result.access_token !== 'string' ||
        !Number.isFinite(result.expires_in) || result.expires_in <= 0) {
      throw new Error('Spotify could not complete authorization. Check the callback URL and try again.');
    }
    return { token: result.access_token, expiresAt: Date.now() + result.expires_in * 1000 };
  } finally {
    popup.close();
  }
}
