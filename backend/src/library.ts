import { BadRequestException, Injectable } from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { Catalog, Track, trackView } from './catalog.js';
import { Database } from './database.js';

export const csvLikedSongsKey = 'csv-liked-songs';

@Injectable()
export class Library {
  constructor(private readonly db: Database, private readonly catalog: Catalog) {}

  async get(listener: string) {
    const [likes, history, playlists] = await Promise.all([
      this.db.pool.query<{ track: Track }>(
        `SELECT c.track FROM library_likes l JOIN catalog c ON c.id = l.track_id
         WHERE l.listener_id = $1 ORDER BY l.added_at DESC LIMIT 500`, [listener]),
      this.db.pool.query<{ track: Track; played_at: Date }>(
        `SELECT c.track, h.played_at FROM history h JOIN catalog c ON c.id = h.track_id
         WHERE h.listener_id = $1 ORDER BY h.played_at DESC LIMIT 100`, [listener]),
      this.db.pool.query<{ id: string; name: string; track_ids: string[]; tracks: Track[]; source_key: string | null }>(
        `SELECT p.id, p.name, p.track_ids, p.source_key,
           COALESCE((
             SELECT jsonb_agg(c.track ORDER BY q.position)
             FROM unnest(p.track_ids) WITH ORDINALITY AS q(track_id, position)
             JOIN catalog c ON c.id = q.track_id
           ), '[]'::jsonb) AS tracks
         FROM playlists p
         WHERE p.listener_id = $1
         ORDER BY p.imported_at DESC
         LIMIT 200`,
        [listener]),
    ]);
    return {
      likes: likes.rows.map(({ track }) => trackView(track)),
      history: history.rows.map(({ track, played_at }) => ({ track: trackView(track), playedAt: played_at })),
      playlists: playlists.rows.map(({ source_key, ...playlist }) => ({
        ...playlist,
        sourceKey: /^(youtube|spotify)-link:/.test(source_key ?? '') ? source_key : undefined,
        tracks: Array.isArray(playlist.tracks) ? playlist.tracks.map(trackView) : [],
      })),
    };
  }

  async like(listener: string, id: string, liked: boolean) {
    if (liked) {
      await this.catalog.requireTrack(id, listener);
      await this.db.pool.query(
        'INSERT INTO library_likes(listener_id, track_id) VALUES ($1, $2) ON CONFLICT DO NOTHING',
        [listener, id],
      );
    } else {
      await this.db.pool.query('DELETE FROM library_likes WHERE listener_id = $1 AND track_id = $2', [listener, id]);
    }
    return { liked };
  }

  async getCsvLikedSongs(listener: string) {
    const { rows: [playlist] } = await this.db.pool.query<{ id: string; name: string; tracks: Track[] }>(
      `SELECT p.id, p.name, COALESCE(
         (SELECT jsonb_agg(c.track ORDER BY q.position)
          FROM unnest(p.track_ids) WITH ORDINALITY AS q(track_id, position)
          JOIN catalog c ON c.id = q.track_id), '[]'::jsonb
       ) AS tracks
       FROM playlists p WHERE p.listener_id = $1 AND p.source_key = $2`,
      [listener, csvLikedSongsKey],
    );
    return playlist ? { ...playlist, tracks: playlist.tracks.map(trackView) } : null;
  }

  async likeImported(listener: string, row: unknown, liked: boolean) {
    const track = this.catalog.imported(row, listener);
    if (liked) await this.catalog.save([track]);
    return this.like(listener, track.id, liked);
  }

  async record(listener: string, id: string) {
    await this.catalog.requireTrack(id, listener);
    await this.db.pool.query(
      `INSERT INTO history(listener_id, track_id) VALUES ($1, $2)
       ON CONFLICT (listener_id, track_id) DO UPDATE SET played_at = now()`,
      [listener, id],
    );
    return { recorded: true };
  }

  async queue(listener: string) {
    const { rows: [row] } = await this.db.pool.query<{ track_ids: string[]; current_index: number }>(
      'SELECT track_ids, current_index FROM queues WHERE listener_id = $1', [listener],
    );
    if (!row) return { trackIds: [], currentIndex: -1, tracks: [] };
    const { rows } = await this.db.pool.query<{ track: Track }>(
      `SELECT catalog.track FROM unnest($1::text[]) WITH ORDINALITY AS q(id, position)
       JOIN catalog ON catalog.id = q.id ORDER BY q.position`, [row.track_ids],
    );
    return {
      trackIds: row.track_ids,
      currentIndex: row.current_index,
      tracks: rows.map(({ track }) => trackView(track)),
    };
  }

  async saveQueue(listener: string, trackIds: string[], currentIndex: number) {
    if (!Number.isInteger(currentIndex) || (trackIds.length === 0
      ? currentIndex !== -1 : currentIndex < 0 || currentIndex >= trackIds.length)) {
      throw new BadRequestException('Queue index is out of range.');
    }
    const distinct = [...new Set(trackIds)];
    const { rows: [result] } = await this.db.pool.query<{ count: number }>(
      `SELECT count(*)::int AS count FROM catalog WHERE id = ANY($1::text[])
       AND (track->>'ownerId' IS NULL OR track->>'ownerId' = $2)`, [distinct, listener],
    );
    if (result.count !== distinct.length) throw new BadRequestException('Queue contains an unknown track.');
    await this.db.pool.query(
      `INSERT INTO queues(listener_id, track_ids, current_index) VALUES ($1, $2, $3)
       ON CONFLICT (listener_id) DO UPDATE SET track_ids = EXCLUDED.track_ids, current_index = EXCLUDED.current_index`,
      [listener, trackIds, currentIndex],
    );
    return this.queue(listener);
  }

  async import(listener: string, name: string, rows: unknown[], sourceKey?: string, external = false) {
    const resolve = async (row: unknown) => {
      if (row && typeof row === 'object' && 'trackId' in row) {
        if (typeof row.trackId !== 'string' || !row.trackId || row.trackId.length > 160) {
          throw new BadRequestException('Invalid catalog track ID.');
        }
        return this.catalog.requireTrack(row.trackId, listener);
      }
      return this.catalog.imported(row, listener, external ? sourceKey : undefined);
    };
    const tracks = [];
    for (let index = 0; index < rows.length; index += 20) {
      tracks.push(...await Promise.all(rows.slice(index, index + 20).map(resolve)));
    }
    await this.catalog.save(tracks.filter((track) => track.provider === 'import'));
    const trackIds = tracks.map((track) => track.id);
    const { rows: [playlist] } = await this.db.pool.query<{ id: string }>(
      `INSERT INTO playlists(id, listener_id, name, track_ids, source_key) VALUES ($1, $2, $3, $4, $5)
       ON CONFLICT (listener_id, source_key) DO UPDATE SET
         name = EXCLUDED.name, track_ids = EXCLUDED.track_ids
       RETURNING id`,
      [randomUUID(), listener, name, trackIds, sourceKey ?? null],
    );
    return { id: playlist.id, name, trackIds, tracks: tracks.map(trackView) };
  }

  async recommendations(listener: string | null, artist?: string) {
    let seed = artist;
    const known = new Set<string>();
    if (listener) {
      const state = await this.get(listener);
      seed = state.history[0]?.track.artist || state.likes[0]?.artist || seed;
      for (const track of state.likes) known.add(track.id);
      for (const item of state.history) known.add(item.track.id);
    }
    const [related, trending, similarArtist] = await Promise.all([
      seed ? this.catalog.search(seed, 20).catch(() => []) : [],
      this.catalog.trending(30).catch(() => []),
      seed ? this.similarArtist(seed) : null,
    ]);
    const discovery = similarArtist ? await this.catalog.search(similarArtist, 8).catch(() => []) : [];
    const tracks = new Map<string, Track>();
    for (const track of [...related, ...discovery, ...trending]) {
      if (track.streamable && !known.has(track.id)) tracks.set(track.id, track);
    }
    return [...tracks.values()].slice(0, 20);
  }

  private async similarArtist(artist: string): Promise<string | null> {
    const apiKey = process.env.LASTFM_API_KEY;
    if (!apiKey) return null;
    const url = new URL('https://ws.audioscrobbler.com/2.0/');
    url.search = new URLSearchParams({
      method: 'artist.getsimilar', artist, api_key: apiKey, format: 'json', limit: '1',
    }).toString();
    try {
      const response = await fetch(url, {
        signal: AbortSignal.timeout(2500), redirect: 'error',
      });
      if (!response.ok) return null;
      const data = await response.json() as { similarartists?: { artist?: { name?: string }[] } };
      const name = data.similarartists?.artist?.[0]?.name;
      return typeof name === 'string' && name.length <= 120 ? name : null;
    } catch {
      return null;
    }
  }
}
