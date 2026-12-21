import { Injectable, OnApplicationShutdown, OnModuleInit } from '@nestjs/common';
import { Pool } from 'pg';

@Injectable()
export class Database implements OnModuleInit, OnApplicationShutdown {
  readonly pool: Pool;

  constructor() {
    if (!process.env.DATABASE_URL) throw new Error('DATABASE_URL is required');
    this.pool = new Pool({
      connectionString: process.env.DATABASE_URL,
      max: 10,
      connectionTimeoutMillis: 5000,
    });
  }

  async onModuleInit() {
    const directUrl = process.env.DIRECT_URL;
    const migrations = directUrl
      ? new Pool({ connectionString: directUrl, max: 1, connectionTimeoutMillis: 5000 })
      : this.pool;
    try {
      await migrations.query(`
      CREATE TABLE IF NOT EXISTS catalog (
        id text PRIMARY KEY,
        track jsonb NOT NULL,
        updated_at timestamptz NOT NULL DEFAULT now()
      );
      CREATE TABLE IF NOT EXISTS listeners (
        id uuid PRIMARY KEY,
        email text NOT NULL UNIQUE,
        password_hash text NOT NULL
      );
      CREATE TABLE IF NOT EXISTS sessions (
        token_hash text PRIMARY KEY,
        listener_id uuid NOT NULL REFERENCES listeners(id) ON DELETE CASCADE,
        expires_at timestamptz NOT NULL
      );
      CREATE TABLE IF NOT EXISTS library_likes (
        listener_id uuid REFERENCES listeners(id) ON DELETE CASCADE,
        track_id text REFERENCES catalog(id),
        added_at timestamptz NOT NULL DEFAULT now(),
        PRIMARY KEY (listener_id, track_id)
      );
      CREATE TABLE IF NOT EXISTS history (
        listener_id uuid REFERENCES listeners(id) ON DELETE CASCADE,
        track_id text REFERENCES catalog(id),
        played_at timestamptz NOT NULL DEFAULT now(),
        PRIMARY KEY (listener_id, track_id)
      );
      CREATE TABLE IF NOT EXISTS queues (
        listener_id uuid PRIMARY KEY REFERENCES listeners(id) ON DELETE CASCADE,
        track_ids text[] NOT NULL,
        current_index int NOT NULL
      );
      CREATE TABLE IF NOT EXISTS playlists (
        id uuid PRIMARY KEY,
        listener_id uuid NOT NULL REFERENCES listeners(id) ON DELETE CASCADE,
        name text NOT NULL,
        track_ids text[] NOT NULL,
        imported_at timestamptz NOT NULL DEFAULT now()
      );
      ALTER TABLE playlists ADD COLUMN IF NOT EXISTS source_key text;
      CREATE UNIQUE INDEX IF NOT EXISTS qube_playlist_source
        ON playlists(listener_id, source_key);
      CREATE TABLE IF NOT EXISTS imported_match_runs (
        listener_id uuid PRIMARY KEY REFERENCES listeners(id) ON DELETE CASCADE,
        enabled boolean NOT NULL DEFAULT true
      );
      CREATE TABLE IF NOT EXISTS imported_matches (
        listener_id uuid NOT NULL REFERENCES listeners(id) ON DELETE CASCADE,
        track_id text NOT NULL REFERENCES catalog(id) ON DELETE CASCADE,
        status text NOT NULL DEFAULT 'pending',
        recording jsonb,
        attempts integer NOT NULL DEFAULT 0,
        next_attempt_at timestamptz NOT NULL DEFAULT now(),
        PRIMARY KEY (listener_id, track_id)
      );
      CREATE INDEX IF NOT EXISTS qube_imported_matches_due
        ON imported_matches(next_attempt_at) WHERE status = 'pending';
      CREATE TABLE IF NOT EXISTS web_vaults (
        listener_id uuid PRIMARY KEY REFERENCES listeners(id) ON DELETE CASCADE,
        envelope jsonb NOT NULL,
        revision integer NOT NULL DEFAULT 1
      );
      CREATE TABLE IF NOT EXISTS taste_profiles (
        listener_id uuid PRIMARY KEY REFERENCES listeners(id) ON DELETE CASCADE,
        languages text[] NOT NULL DEFAULT '{}',
        genres text[] NOT NULL DEFAULT '{}',
        favorite_artists text[] NOT NULL DEFAULT '{}',
        blocked_artists text[] NOT NULL DEFAULT '{}',
        disliked_track_ids text[] NOT NULL DEFAULT '{}',
        long_term_weights jsonb NOT NULL DEFAULT '{}'::jsonb,
        session_weights jsonb NOT NULL DEFAULT '{}'::jsonb,
        updated_at timestamptz NOT NULL DEFAULT now()
      );
      CREATE TABLE IF NOT EXISTS playback_events (
        event_id text PRIMARY KEY,
        listener_id uuid NOT NULL REFERENCES listeners(id) ON DELETE CASCADE,
        schema_version text NOT NULL DEFAULT 'v1',
        session_id text NOT NULL,
        track_id text NOT NULL,
        event text NOT NULL,
        duration_ms integer,
        played_ms integer,
        completion_ratio double precision,
        liked boolean,
        skipped boolean NOT NULL DEFAULT false,
        skip_reason text,
        source text,
        impression_id text,
        queue_position integer,
        device text,
        local_hour integer,
        language text,
        model_version text NOT NULL DEFAULT 'v1',
        occurred_at timestamptz NOT NULL DEFAULT now(),
        created_at timestamptz NOT NULL DEFAULT now()
      );
      CREATE INDEX IF NOT EXISTS qube_history_by_listener ON history(listener_id, played_at DESC);
      CREATE INDEX IF NOT EXISTS qube_events_by_listener ON playback_events(listener_id, occurred_at DESC);
      `);
    } finally {
      if (migrations !== this.pool) await migrations.end();
    }
  }

  async onApplicationShutdown() {
    await this.pool.end();
  }
}
