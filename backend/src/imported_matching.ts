import { Injectable, Logger, OnApplicationBootstrap, OnModuleDestroy } from '@nestjs/common';
import { Database } from './database.js';
import { csvLikedSongsKey } from './library.js';
import { evaluateRecordingMatch, normalize, Recording } from './matching.js';

type SaavnRecording = Recording & { videoId: string; thumbnailUrl: string };
type Job = { listener_id: string; track_id: string; attempts: number; track: Recording };

function object(value: unknown): Record<string, unknown> {
  return value && typeof value === 'object' ? value as Record<string, unknown> : {};
}

function text(value: unknown) {
  return typeof value === 'string' ? value.trim() : '';
}

function candidate(value: unknown): SaavnRecording | null {
  const row = object(value);
  const id = text(row.id);
  const title = text(row.name);
  const primary = object(row.artists).primary;
  const artist = (Array.isArray(primary) ? primary.map((item) => text(object(item).name))
    .filter(Boolean).join(', ') : '') || text(row.primaryArtists);
  const duration = Number(row.duration);
  if (!/^[A-Za-z0-9_-]{1,80}$/.test(id) || !title || !artist || !(duration > 0 && Number.isFinite(duration))) return null;
  const images = Array.isArray(row.image) ? row.image : [row.image];
  const thumbnailUrl = images.map((image) => text(object(image).url ?? object(image).link ?? image))
    .filter((url) => /^https:\/\//i.test(url)).at(-1) ?? '';
  return {
    videoId: 'jiosaavn:' + id, title, artist, durationSeconds: duration, thumbnailUrl,
    album: text(object(row.album).name) || undefined,
    isrc: text(row.isrc) || undefined,
  };
}

function resolveRecording(target: Recording, candidates: SaavnRecording[]) {
  const unique = [...new Map(candidates.map((track) => [track.videoId, track])).values()];
  const artists = (value: string) => new Set(value.split(/[,;]/).map(normalize).filter(Boolean));
  const wanted = artists(target.artist);
  const exact = unique.filter((track) => {
    const found = artists(track.artist);
    return normalize(target.title) === normalize(track.title) && wanted.size > 0 &&
      found.size === wanted.size && [...wanted].every((name) => found.has(name));
  });
  if (!target.durationSeconds && !target.isrc) return exact.length === 1 ? exact[0] : null;
  const firstArtist = target.artist.split(';')[0].trim();
  const durationMatch = evaluateRecordingMatch({ ...target, artist: firstArtist }, unique).selected;
  if (durationMatch) return durationMatch;
  return null;
}

@Injectable()
export class ImportedMatching implements OnApplicationBootstrap, OnModuleDestroy {
  private readonly logger = new Logger(ImportedMatching.name);
  private timer?: ReturnType<typeof setTimeout>;
  private running?: Promise<void>;
  private stopped = false;

  constructor(private readonly db: Database) {}

  onApplicationBootstrap() { this.schedule(1000); }

  async onModuleDestroy() {
    this.stopped = true;
    clearTimeout(this.timer);
    await this.running;
  }

  private schedule(delay: number) {
    if (this.stopped) return;
    this.timer = setTimeout(() => { this.running = this.tick(); }, delay);
    this.timer.unref();
  }

  async setEnabled(listener: string, enabled: boolean) {
    await this.db.pool.query(
      `WITH work AS (
         INSERT INTO imported_matches(listener_id, track_id)
         SELECT DISTINCT p.listener_id, c.id FROM playlists p
         JOIN catalog c ON c.id = ANY(p.track_ids)
         WHERE $3 AND p.listener_id = $1 AND p.source_key = $2
           AND c.track->>'provider' = 'import' AND c.track->>'unavailable' IS DISTINCT FROM 'true'
         ON CONFLICT (listener_id, track_id) DO NOTHING
       )
       INSERT INTO imported_match_runs(listener_id, enabled) VALUES ($1, $3)
       ON CONFLICT (listener_id) DO UPDATE SET enabled = EXCLUDED.enabled`,
      [listener, csvLikedSongsKey, enabled],
    );
  }

  async snapshot(listener: string) {
    const result = await this.db.pool.query<{ enabled: boolean; jobs: { trackId: string; status: string; recording: SaavnRecording | null }[] }>(
      `SELECT COALESCE(r.enabled, false) AS enabled, COALESCE(
         (SELECT jsonb_agg(jsonb_build_object('trackId', m.track_id, 'status', m.status, 'recording', m.recording))
          FROM imported_matches m
          WHERE m.listener_id = p.listener_id AND m.track_id = ANY(p.track_ids)), '[]'::jsonb
       ) AS jobs FROM playlists p
       LEFT JOIN imported_match_runs r ON r.listener_id = p.listener_id
       WHERE p.listener_id = $1 AND p.source_key = $2`,
      [listener, csvLikedSongsKey],
    );
    return result.rows[0] ?? { enabled: false, jobs: [] };
  }

  private async tick() {
    let delay = 4000;
    try {
      const { rows: [job] } = await this.db.pool.query<Job>(
        `WITH claim AS (
           SELECT m.listener_id, m.track_id FROM imported_matches m
           JOIN imported_match_runs r ON r.listener_id = m.listener_id AND r.enabled
           JOIN playlists p ON p.listener_id = m.listener_id AND p.source_key = $1
           WHERE m.status = 'pending' AND m.next_attempt_at <= now() AND m.track_id = ANY(p.track_ids)
           ORDER BY m.next_attempt_at, m.track_id LIMIT 1 FOR UPDATE OF m SKIP LOCKED
         )
         UPDATE imported_matches m SET attempts = m.attempts + 1, next_attempt_at = now() + interval '90 seconds'
         FROM claim, catalog c
         WHERE m.listener_id = claim.listener_id AND m.track_id = claim.track_id AND c.id = m.track_id
         RETURNING m.listener_id, m.track_id, m.attempts, c.track`,
        [csvLikedSongsKey],
      );
      if (!job) return;
      delay = 850;
      let match: SaavnRecording | null;
      try {
        const primary = job.track.artist.split(';')[0].trim();
        let tracks = await this.search(`${job.track.title} ${primary}`);
        if (!tracks.length) tracks = await this.search(job.track.title);
        match = resolveRecording(job.track, tracks);
      } catch {
        const seconds = Math.min(600, 15 * 2 ** Math.min(job.attempts, 6));
        await this.db.pool.query(
          `UPDATE imported_matches SET next_attempt_at = now() + make_interval(secs => $4)
           WHERE listener_id = $1 AND track_id = $2 AND attempts = $3`,
          [job.listener_id, job.track_id, job.attempts, seconds],
        );
        delay = 12_000;
        return;
      }
      await this.db.pool.query(
        `UPDATE imported_matches SET status = $4, recording = $5
         WHERE listener_id = $1 AND track_id = $2 AND attempts = $3`,
        [job.listener_id, job.track_id, job.attempts, match ? 'matched' : 'review', match],
      );
    } catch {
      this.logger.warn('Could not process the imported matching queue. Retrying.');
    } finally {
      this.schedule(delay);
    }
  }

  private async search(query: string): Promise<SaavnRecording[]> {
    const servers = process.env.SAAVN_API_BASE_URL
      ? [process.env.SAAVN_API_BASE_URL]
      : ['https://saavn.sumit.co', 'https://saavn.bycomsolutions.com'];
    for (const server of servers) {
      try {
        const url = new URL('/api/search/songs', server);
        if (url.protocol !== 'https:') continue;
        url.search = new URLSearchParams({ query: query.slice(0, 200), page: '0', limit: '20' }).toString();
        const response = await fetch(url, { signal: AbortSignal.timeout(6500), redirect: 'error' });
        if (!response.ok) continue;
        const body = object(await response.json());
        const results = object(body.data).results;
        if (body.success === false || !Array.isArray(results)) continue;
        return results.map(candidate).filter((track): track is SaavnRecording => track !== null);
      } catch {
        // Try the configured backup provider before delaying the job.
      }
    }
    throw new Error('Saavn search is unavailable.');
  }
}
