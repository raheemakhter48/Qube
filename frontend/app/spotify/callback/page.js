'use client';

import { useEffect, useRef, useState } from 'react';
import { spotifyCallbackChannel } from '../../../spotify.js';

export default function SpotifyCallbackPage() {
  const handled = useRef(false);
  const [message, setMessage] = useState('Returning to Qube…');

  useEffect(() => {
    if (handled.current) return;
    handled.current = true;
    const params = new URLSearchParams(window.location.search);
    history.replaceState(null, '', window.location.pathname);
    const state = params.get('state');
    if (!state || !/^[A-Za-z0-9_-]{43}$/.test(state)) {
      setMessage('Spotify did not return an authorization request. Go back to Qube and try again.');
      return;
    }
    const channel = new BroadcastChannel(spotifyCallbackChannel(state));
    channel.postMessage({ state, code: params.get('code'), error: params.get('error') });
    channel.close();
    setMessage('You can close this window and return to Qube.');
  }, []);

  return <main className="content"><h1>Spotify connection</h1><p>{message}</p></main>;
}
