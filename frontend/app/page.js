'use client';

import { useEffect, useRef } from 'react';
import { mountPlayer } from '../player.js';

const GENRE_CARDS = [
  { label: 'Pakistani Romantic', query: 'Atif Aslam', bg: 'linear-gradient(135deg, #1b5e36, #0f2b1b)' },
  { label: 'Punjabi Hits', query: 'Punjabi hits', bg: 'linear-gradient(135deg, #b84a1e, #4a1c0c)' },
  { label: 'Bollywood', query: 'Arijit Singh', bg: 'linear-gradient(135deg, #8b1e4d, #360c20)' },
  { label: 'Hip-Hop', query: 'Seedhe Maut', bg: 'linear-gradient(135deg, #4b319c, #1d123f)' },
  { label: 'English Pop', query: 'The Weeknd', bg: 'linear-gradient(135deg, #1e5b8b, #0c263c)' },
  { label: 'Acoustic & Soft', query: 'Acoustic', bg: 'linear-gradient(135deg, #6d4c26, #2d1f10)' },
  { label: 'Lo-Fi & Chill', query: 'Lo-fi', bg: 'linear-gradient(135deg, #216e75, #0e2e31)' },
  { label: 'Trending Now', query: 'Trending', bg: 'linear-gradient(135deg, #1db954, #0f4722)' },
];

export default function PlayerPage() {
  const root = useRef(null);
  useEffect(() => mountPlayer(root.current), []);

  return (
    <div className="app" ref={root}>
      <header className="topbar">
        <div className="topbar-left">
          <a className="brand" href="#home" aria-label="Qube home">
            <span className="brand-mark" aria-hidden="true">
              <img src="/qube-logo.jpg" alt="" className="brand-logo" />
            </span>
          </a>
          <button id="nav-home" className="home-circle-btn" type="button" aria-current="page" title="Home" aria-label="Home">
            <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="2.1" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
              <path d="M3 10.5 12 3l9 7.5" />
              <path d="M5 9.5V19a1 1 0 0 0 1 1h4v-6h4v6h4a1 1 0 0 0 1-1V9.5" />
            </svg>
          </button>
          <form id="search" className="search-pill">
            <span className="search-icon" aria-hidden="true">
              <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                <circle cx="11" cy="11" r="7" />
                <path d="m20 20-3.5-3.5" />
              </svg>
            </span>
            <label className="sr-only" htmlFor="query">Search songs or artists</label>
            <input id="query" type="search" placeholder="What do you want to play?" maxLength={120} required />
            <button id="voice-search" type="button" className="search-action-icon" title="Voice search" aria-label="Voice search">
              <svg viewBox="0 0 24 24" width="17" height="17" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                <rect x="9" y="3" width="6" height="11" rx="3" />
                <path d="M5 10a7 7 0 0 0 14 0" />
                <line x1="12" y1="17" x2="12" y2="21" />
              </svg>
            </button>
            <button type="submit" className="sr-only">Search</button>
          </form>
        </div>
        <div className="account-menu">
          <button id="nav-explore" type="button" className="topbar-pill" title="Explore">Explore</button>
          <button id="nav-ai" type="button" className="topbar-pill topbar-pill-light" title="Ask AI">Ask AI</button>
          <button id="toggle-right" type="button" className="topbar-icon-btn" aria-pressed="true" title="Toggle Now Playing panel" aria-label="Toggle Now Playing panel">
            <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
              <rect x="3" y="4" width="18" height="16" rx="2" />
              <line x1="15" y1="4" x2="15" y2="20" />
            </svg>
          </button>
          <span id="identity"></span>
          <button id="open-account" className="topbar-pill topbar-pill-light">Sign in</button>
          <button id="logout" className="topbar-pill" hidden>Sign out</button>
          <button
            id="mobile-menu-btn"
            className="mobile-menu-btn"
            type="button"
            aria-label="Open navigation menu"
            aria-expanded="false"
            aria-controls="main-nav"
          >
            <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round">
              <line x1="3" y1="6" x2="21" y2="6" />
              <line x1="3" y1="12" x2="21" y2="12" />
              <line x1="3" y1="18" x2="21" y2="18" />
            </svg>
          </button>
        </div>
      </header>

      <aside className="sidebar" id="sidebar" aria-label="Your Library sidebar">
        <div className="sidebar-header">
          <strong>Your Library</strong>
        </div>
        <nav id="main-nav" aria-label="Music navigation">
          <div className="drawer-header">
            <span className="brand">
              <span className="brand-mark" aria-hidden="true">
                <img src="/qube-logo.jpg" alt="" className="brand-logo" />
              </span>
              Qube
            </span>
            <button id="mobile-menu-close" className="mobile-menu-btn" type="button" aria-label="Close menu">
              <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" aria-hidden="true">
                <line x1="18" y1="6" x2="6" y2="18" />
                <line x1="6" y1="6" x2="18" y2="18" />
              </svg>
            </button>
          </div>
          <div className="sidebar-chips">
            <button id="nav-library" type="button" className="sidebar-chip">Library</button>
            <button id="nav-search" type="button" className="sidebar-chip">Search</button>
            <button id="nav-queue" type="button" className="sidebar-chip">Queue</button>
            <button id="nav-settings" type="button" className="sidebar-chip">Settings</button>
          </div>
          <div className="sidebar-list">
            <button type="button" className="lib-row" onClick={() => document.getElementById('nav-library')?.click()}>
              <span className="lib-tile lib-tile-liked" aria-hidden="true">
                <svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor">
                  <path d="M12 21s-7-4.5-9.2-9C1.1 8.5 3.1 4.5 7 4.5c2 0 3.7 1.1 5 2.7 1.3-1.6 3-2.7 5-2.7 3.9 0 5.9 4 4.2 7.5C19 16.5 12 21 12 21Z" />
                </svg>
              </span>
              <span className="lib-meta">
                <strong>Liked Songs</strong>
                <small>Saved &amp; cloud library</small>
              </span>
            </button>
            <button type="button" className="lib-row" onClick={() => document.getElementById('nav-explore')?.click()}>
              <span className="lib-tile lib-tile-explore" aria-hidden="true">
                <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2">
                  <circle cx="12" cy="12" r="9" />
                  <polygon points="16.24 7.76 14.12 14.12 7.76 16.24 9.88 9.88 16.24 7.76" />
                </svg>
              </span>
              <span className="lib-meta">
                <strong>Explore</strong>
                <small>Moods &amp; genres</small>
              </span>
            </button>
            <button type="button" className="lib-row" onClick={() => document.getElementById('nav-ai')?.click()}>
              <span className="lib-tile lib-tile-ai" aria-hidden="true">
                <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2">
                  <path d="M12 3l1.9 5.8a2 2 0 0 0 1.3 1.3L21 12l-5.8 1.9a2 2 0 0 0-1.3 1.3L12 21l-1.9-5.8a2 2 0 0 0-1.3-1.3L3 12l5.8-1.9a2 2 0 0 0 1.3-1.3Z" />
                </svg>
              </span>
              <span className="lib-meta">
                <strong>Ask AI</strong>
                <small>Smart playlist builder</small>
              </span>
            </button>
            <button type="button" className="lib-row" onClick={() => document.getElementById('nav-queue')?.click()}>
              <span className="lib-tile" aria-hidden="true">
                <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2">
                  <line x1="4" y1="6" x2="20" y2="6" />
                  <line x1="4" y1="12" x2="14" y2="12" />
                  <line x1="4" y1="18" x2="12" y2="18" />
                  <polygon points="16 14 21 17 16 20 16 14" />
                </svg>
              </span>
              <span className="lib-meta">
                <strong>Playing Queue</strong>
                <small>Up next &amp; cloud queue</small>
              </span>
            </button>
            <button type="button" className="lib-row" onClick={() => document.getElementById('nav-settings')?.click()}>
              <span className="lib-tile" aria-hidden="true">
                <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2">
                  <circle cx="12" cy="12" r="3" />
                  <path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09a1.65 1.65 0 0 0-1-1.51 1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09a1.65 1.65 0 0 0 1.51-1 1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33h.01a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82v.01a1.65 1.65 0 0 0 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1Z" />
                </svg>
              </span>
              <span className="lib-meta">
                <strong>Settings</strong>
                <small>Privacy &amp; taste</small>
              </span>
            </button>
          </div>
        </nav>
        <div id="nav-backdrop" className="nav-backdrop" hidden />
      </aside>

      <main className="content">
        <section id="home-panel" aria-labelledby="home-title">
          <div className="home-filter-bar">
            <span className="home-pill active">All</span>
            <button id="browse" type="button" className="home-pill">Trending</button>
          </div>
          <h1 id="home-title" className="sr-only">Quick Picks &amp; Trending</h1>
          <div className="heading">
            <h2 id="trending-title">Quick Picks</h2>
          </div>
          <p id="home-status" role="status"></p>
          <ul id="trending" className="quick-picks-grid">
            <li className="skeleton-card" aria-hidden="true" />
            <li className="skeleton-card" aria-hidden="true" />
            <li className="skeleton-card" aria-hidden="true" />
            <li className="skeleton-card" aria-hidden="true" />
            <li className="skeleton-card" aria-hidden="true" />
            <li className="skeleton-card" aria-hidden="true" />
          </ul>
          <div className="heading"><h2>Made for you · Daily Mixes</h2></div>
          <div id="daily-mixes" className="track-grid"></div>
          <div className="heading"><h2>Discover</h2></div>
          <ul id="discover-tracks" className="track-grid"></ul>
        </section>

        <section id="ai-panel" aria-labelledby="ai-title" hidden>
          <h1 id="ai-title">Ask Music · AI Playlist Builder</h1>
          <p>Describe a mood, language, or artist and Qube will build a playable queue from the real catalog.</p>
          <form id="ai-form" className="account-form" style={{ maxWidth: '38rem' }}>
            <label htmlFor="ai-prompt">What vibe do you want?
              <input id="ai-prompt" placeholder="e.g. Late night soft Atif Aslam romantic or Punjabi gym hits" maxLength={180} required />
            </label>
            <button id="ai-generate" type="submit">Generate playlist</button>
            <p id="ai-status" role="status"></p>
          </form>
          <div className="heading">
            <h2>Generated tracks</h2>
            <button id="ai-play-all" type="button" hidden>Play all</button>
          </div>
          <ul id="ai-results" className="track-list"></ul>
        </section>

        <section id="explore-panel" aria-labelledby="explore-title" hidden>
          <h1 id="explore-title">Explore Moods &amp; Genres</h1>
          <p>Jump straight into curated moods, languages, and artists.</p>
          <div className="genre-grid" id="genre-grid">
            {GENRE_CARDS.map((card) => (
              <button
                key={card.label}
                type="button"
                className="genre-card"
                data-genre-query={card.query}
                style={{ background: card.bg }}
              >
                <span>{card.label}</span>
              </button>
            ))}
          </div>
        </section>

        <section id="search-panel" aria-labelledby="search-title" hidden>
          <h1 id="search-title">Search</h1>
          <div className="filter-pills" role="group" aria-label="Search filters">
            <button type="button" className="filter-pill" data-search-filter="all" aria-pressed="true">All</button>
            <button type="button" className="filter-pill" data-search-filter="songs" aria-pressed="false">Songs</button>
            <button type="button" className="filter-pill" data-search-filter="artists" aria-pressed="false">Artists</button>
            <button type="button" className="filter-pill" data-search-filter="albums" aria-pressed="false">Albums</button>
          </div>
          <div className="history-chips" id="search-history"></div>
          <p id="catalog-status" role="status"></p>
          <ul id="results" className="track-list"></ul>
        </section>

        <section id="library-panel" aria-labelledby="library-title" hidden>
          <h1 id="library-title" tabIndex={-1}>Your library</h1>
          <section id="library-guest">
            <p>Sign in to see your saved songs and playlists.</p>
            <button id="library-sign-in">Sign in to Qube</button>
          </section>
          <form id="unlock" className="account-form" hidden>
            <label>Library passphrase <input name="passphrase" type="password" autoComplete="off" required /></label>
            <label id="confirm-label" hidden>Confirm passphrase <input name="confirmation" type="password" autoComplete="off" disabled /></label>
            <p id="passphrase-note"></p>
            <button id="unlock-button">Unlock library</button>
          </form>
          <section id="cloud-library" hidden>
            <div className="heading"><h2>Cloud library</h2><button id="refresh-cloud">Refresh</button></div>
            <details className="playlist-import">
              <summary>Import a playlist link (YouTube Music / Spotify)</summary>
              <form id="playlist-import-form" className="account-form">
                <label htmlFor="playlist-link">Playlist URL
                  <input id="playlist-link" type="url" placeholder="https://music.youtube.com/playlist?list=..." required />
                </label>
                <div id="spotify-authorization" hidden>
                  <button id="connect-spotify" type="button">Connect Spotify</button>
                  <p id="spotify-status" role="status"></p>
                </div>
                <button type="submit">Import playlist</button>
                <p id="playlist-import-status" role="status"></p>
              </form>
            </details>
            <h3>Liked songs</h3>
            <ul id="cloud-likes" className="track-list"></ul>
            <h3>Playlists</h3>
            <div id="cloud-playlists"></div>
          </section>
          <section id="library" className="private-library" hidden>
            <div className="heading">
              <h3>Private CSV library</h3>
              <button id="lock" type="button">Lock</button>
            </div>
            <label className="import">Import liked songs CSV <input id="csv" type="file" accept=".csv,text/csv" /></label>
            <button id="add-to-app" type="button">Add to app</button>
            <p id="csv-status" role="status"></p>
            <details id="imported-songs">
              <summary id="imported-songs-title">Imported songs</summary>
              <p>Find match sends the selected title and artist to catalog search.</p>
              <ul id="liked" className="track-list"></ul>
            </details>
          </section>
          <p id="library-status" role="status"></p>
        </section>

        <section id="queue-panel" aria-labelledby="queue-title" hidden>
          <div className="heading">
            <h1 id="queue-title" style={{ margin: 0 }}>Playing queue</h1>
            <div style={{ display: 'flex', gap: 8 }}>
              <button id="sync-save-queue" type="button">Save to cloud</button>
              <button id="sync-load-queue" type="button">Load cloud queue</button>
            </div>
          </div>
          <p id="queue-empty">Select a track to start a queue.</p>
          <form id="save-playlist" className="account-form" hidden>
            <label>Playlist name <input id="playlist-name" maxLength={160} required /></label>
            <button>Save queue as playlist</button>
            <p id="playlist-status" role="status"></p>
          </form>
          <ul id="queue-list" className="track-list"></ul>
        </section>

        <section id="settings-panel" aria-labelledby="settings-title" hidden>
          <h1 id="settings-title">Settings &amp; Personalization</h1>
          <div className="private-library">
            <h3>Privacy &amp; Listening Events</h3>
            <label className="setting-row">
              <input id="consent-toggle" type="checkbox" />
              <span>Share listening events for personalized recommendations (90-day retention)</span>
            </label>
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginTop: 10 }}>
              <button id="delete-events" type="button">Delete listening events</button>
              <button id="reset-personalization" type="button">Reset personalization</button>
              <button id="export-library" type="button">Export library JSON</button>
            </div>
            <p id="settings-status" role="status"></p>
          </div>
          <form id="taste-form" className="private-library account-form" style={{ maxWidth: '38rem' }}>
            <h3>Taste Preferences (Cold Start)</h3>
            <label>Languages <input id="pref-languages" placeholder="Urdu, Punjabi, Hindi, English" /></label>
            <label>Genres / Moods <input id="pref-genres" placeholder="Romantic, Sad, Hip-Hop, Acoustic" /></label>
            <label>Favorite artists <input id="pref-artists" placeholder="Atif Aslam, Arijit Singh" /></label>
            <label>Blocked artists <input id="pref-blocked" placeholder="Comma-separated artists to skip" /></label>
            <button type="submit">Save preferences</button>
          </form>
        </section>
      </main>

      <aside id="right-panel" className="right-panel" aria-label="Now Playing panel">
        <div className="right-panel-header">
          <strong>Now Playing</strong>
          <div className="filter-pills" style={{ margin: 0 }}>
            <button id="panel-tab-queue" type="button" className="filter-pill" aria-pressed="true">Up Next</button>
            <button id="panel-tab-lyrics" type="button" className="filter-pill" aria-pressed="false">Lyrics</button>
          </div>
        </div>
        <div className="right-panel-cover" id="panel-cover" aria-hidden="true">♪</div>
        <div>
          <strong id="panel-title">Nothing playing</strong>
          <small id="panel-artist" style={{ display: 'block', marginTop: 4 }}>Pick a track to begin listening</small>
        </div>
        <div id="panel-queue-wrap">
          <div className="heading"><h3>Up Next</h3></div>
          <ul id="panel-queue" className="track-list"></ul>
        </div>
        <div id="panel-lyrics-wrap" hidden>
          <p id="lyrics-status" role="status"></p>
          <div id="lyrics-lines" className="lyrics-lines"></div>
        </div>
      </aside>

      <footer className="player" id="player-bar">
        <button id="open-full-player" type="button" className="player-track-btn" aria-label="Open full-screen Now Playing">
          <span className="player-cover" id="player-cover" aria-hidden="true">♪</span>
          <span className="track-info">
            <strong id="now-playing">Nothing playing</strong>
            <small id="play-status" role="status"></small>
          </span>
        </button>

        <div className="transport">
          <div className="transport-buttons">
            <button id="shuffle" type="button" aria-pressed="false" title="Shuffle">⇄</button>
            <button id="previous" type="button" aria-label="Previous track" disabled>⏮</button>
            <button id="play-toggle" type="button" className="play-circle" aria-label="Play or Pause">▶</button>
            <button id="next" type="button" aria-label="Next track" disabled>⏭</button>
            <button id="repeat" type="button" aria-label="Repeat off" title="Repeat mode">↻</button>
          </div>
          <div className="seek-row">
            <span id="time-current">0:00</span>
            <input id="seek-slider" type="range" min="0" max="1000" defaultValue="0" aria-label="Seek" />
            <span id="time-duration">0:00</span>
          </div>
          <audio id="audio" preload="none" aria-label="Qube audio player" />
        </div>

        <div className="player-extras">
          <button id="autoplay" type="button" aria-pressed="true" title="Toggle autoplay">Auto</button>
          <button id="mute" type="button" aria-pressed="false" title="Mute (M)">🔊</button>
          <input id="volume-slider" type="range" min="0" max="1" step="0.01" defaultValue="0.9" aria-label="Volume" />
          <select id="speed" aria-label="Playback speed" title="Playback speed">
            <option value="0.75">0.75x</option>
            <option value="1" selected>1x</option>
            <option value="1.25">1.25x</option>
            <option value="1.5">1.5x</option>
            <option value="2">2x</option>
          </select>
          <select id="sleep-timer" aria-label="Sleep timer" title="Sleep timer">
            <option value="0" selected>Timer off</option>
            <option value="15">15m</option>
            <option value="30">30m</option>
            <option value="60">60m</option>
          </select>
        </div>
      </footer>

      <dialog id="now-playing-modal" className="full-player" aria-labelledby="full-title">
        <div className="full-player-header">
          <button id="close-full-player" type="button" aria-label="Close Now Playing">⌄</button>
          <span>NOW PLAYING</span>
          <span style={{ width: 40 }} />
        </div>
        <div className="full-player-body">
          <div className="full-player-cover" id="full-cover" aria-hidden="true">♪</div>
          <div className="full-player-meta">
            <h2 id="full-title">Nothing playing</h2>
            <p id="full-artist">Pick a track to begin listening</p>
          </div>
          <div className="seek-row full-seek">
            <span id="full-time-current">0:00</span>
            <input id="full-seek-slider" type="range" min="0" max="1000" defaultValue="0" aria-label="Seek" />
            <span id="full-time-duration">0:00</span>
          </div>
          <div className="full-controls">
            <button id="full-shuffle" type="button" aria-label="Shuffle">⇄</button>
            <button id="full-prev" type="button" aria-label="Previous">⏮</button>
            <button id="full-play-toggle" type="button" className="play-circle full-play" aria-label="Play or Pause">▶</button>
            <button id="full-next" type="button" aria-label="Next">⏭</button>
            <button id="full-repeat" type="button" aria-label="Repeat">↻</button>
          </div>
        </div>
      </dialog>

      <dialog id="auth-screen" className="auth-screen" aria-labelledby="auth-title">
        <div className="auth-header">
          <span className="brand"><span className="brand-mark" aria-hidden="true"><img src="/qube-logo.jpg" alt="" className="brand-logo" /></span>Qube</span>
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
