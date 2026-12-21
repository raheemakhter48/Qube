'use client';

import { useEffect, useRef } from 'react';
import { mountPlayer } from '../player.js';

export default function PlayerPage() {
  const root = useRef(null);
  useEffect(() => mountPlayer(root.current), []);

  return (
    <div className="app" ref={root}>
      <aside className="sidebar">
        <a className="brand" href="./" aria-label="Qube home"><span className="brand-mark" aria-hidden="true">Q</span>Qube</a>
        <nav aria-label="Music navigation">
          <button id="nav-home" aria-current="page">Home</button>
          <button id="nav-search">Search</button>
          <button id="nav-library">Library</button>
          <button id="nav-queue">Queue</button>
        </nav>
      </aside>
      <main className="content">
        <header className="topbar">
          <form id="search">
            <label className="sr-only" htmlFor="query">Search songs or artists</label>
            <input id="query" type="search" placeholder="Search songs or artists" maxLength={120} required />
            <button type="submit">Search</button>
          </form>
          <div className="account-menu">
            <span id="identity"></span>
            <button id="open-account">Sign in</button>
            <button id="logout" hidden>Sign out</button>
          </div>
        </header>
        <section id="home-panel" aria-labelledby="home-title">
          <div className="hero">
            <div>
              <h1 id="home-title">Find your<br />next track.</h1>
              <button id="browse">Explore trending <span aria-hidden="true">↓</span></button>
            </div>
            <div className="hero-art" aria-hidden="true"><i /><i /><i /></div>
          </div>
          <h2 id="trending-title">Trending now</h2>
          <p id="home-status" role="status"></p>
          <ul id="trending" className="track-grid"></ul>
        </section>
        <section id="search-panel" aria-labelledby="search-title" hidden>
          <h1 id="search-title">Search</h1>
          <p id="catalog-status" role="status"></p>
          <ul id="results" className="track-list"></ul>
        </section>
        <section id="library-panel" aria-labelledby="library-title" hidden>
          <h1 id="library-title" tabIndex={-1}>Your library</h1>
          <section id="library-guest">
            <p>Sign in to see your saved songs and playlists.</p>
            <button id="library-sign-in">Sign in to Qube</button>
          </section>
          <section id="private-library" className="private-library" aria-labelledby="csv-title" hidden>
            <h2 id="csv-title">Import liked songs CSV</h2>
            <p>Choose the <strong>Liked_Songs.csv</strong> file you exported from Spotify.</p>
            <form id="unlock" className="account-form">
              <label>Library passphrase <input name="passphrase" type="password" autoComplete="off" required /></label>
              <label id="confirm-label" hidden>Confirm passphrase <input name="confirmation" type="password" autoComplete="off" disabled /></label>
              <p id="passphrase-note"></p>
              <button id="unlock-button">Unlock library</button>
            </form>
            <section id="library" hidden>
              <div className="heading"><h3>Private liked songs</h3><button id="lock">Lock</button></div>
              <label className="import" htmlFor="csv">Choose CSV file</label>
              <input id="csv" type="file" accept=".csv,text/csv" />
              <div className="heading">
                <p>Add to app shares these song titles and artists with your Qube account.</p>
                <button id="add-to-app" type="button" disabled>Add to app</button>
              </div>
              <details id="imported-songs" className="playlist-import">
                <summary id="imported-songs-title">Imported songs</summary>
                <ul id="liked" className="track-list"></ul>
              </details>
            </section>
            <p id="csv-status" role="status"></p>
          </section>
          <section id="cloud-library" hidden>
            <div className="heading"><h2>Cloud library</h2><button id="refresh-cloud">Refresh</button></div>
            <details id="playlist-import" className="playlist-import">
              <summary>Import playlist</summary>
              <form id="playlist-import-form" className="account-form">
                <label>Spotify or YouTube Music playlist link
                  <input id="playlist-link" type="url" placeholder="https://…" maxLength={2048} required />
                </label>
                <div id="spotify-authorization" hidden>
                  <button type="button" id="connect-spotify">Connect Spotify</button>
                  <p id="spotify-status" role="status"></p>
                </div>
                <p>Paste a public YouTube Music playlist or connect Spotify to import a Spotify playlist. Qube keeps the playlist order.</p>
                <button>Import playlist</button>
                <p id="playlist-import-status" role="status"></p>
              </form>
            </details>
            <h3>Liked songs</h3>
            <ul id="cloud-likes" className="track-list"></ul>
            <h3>Playlists</h3>
            <div id="cloud-playlists"></div>
          </section>
          <p id="library-status" role="status"></p>
        </section>
        <section id="queue-panel" aria-labelledby="queue-title" hidden>
          <h1 id="queue-title">Playing queue</h1>
          <p id="queue-empty">Select a track to start a queue.</p>
          <form id="save-playlist" className="account-form" hidden>
            <label>Playlist name <input id="playlist-name" maxLength={160} required /></label>
            <button>Save queue as playlist</button>
            <p id="playlist-status" role="status"></p>
          </form>
          <ul id="queue-list" className="track-list"></ul>
        </section>
      </main>
      <footer className="player">
        <div className="track-info"><strong id="now-playing">Nothing playing</strong><small id="play-status" role="status"></small></div>
        <div className="transport">
          <button id="previous" aria-label="Previous track" disabled>⏮</button>
          <audio id="audio" controls preload="none" aria-label="Qube audio player" />
          <button id="next" aria-label="Next track" disabled>⏭</button>
        </div>
      </footer>
      <dialog id="auth-screen" className="auth-screen" aria-labelledby="auth-title">
        <div className="auth-header">
          <span className="brand"><span className="brand-mark" aria-hidden="true">Q</span>Qube</span>
          <button id="close-auth" type="button">Back to player</button>
        </div>
        <div className="auth-body">
          <div className="auth-art" aria-hidden="true">
            <div className="hero-art"><i /><i /><i /></div>
          </div>
          <form id="account" className="auth-form">
            <h1 id="auth-title">Sign in to Qube</h1>
            <p>Use the same Qube account on web and mobile.</p>
            <label htmlFor="auth-email">Email</label>
            <input id="auth-email" name="email" type="email" autoComplete="username" required />
            <label htmlFor="auth-password">Password</label>
            <div className="password-field">
              <input id="auth-password" name="password" type="password" autoComplete="current-password" required />
              <button id="show-password" type="button" aria-controls="auth-password" aria-pressed="false">Show</button>
            </div>
            <small id="password-hint" hidden>Use at least 12 characters.</small>
            <p id="auth-status" role="alert"></p>
            <button id="auth-submit" type="submit">Sign in</button>
            <button id="auth-switch" type="button">Create a Qube account</button>
          </form>
        </div>
      </dialog>
    </div>
  );
}
