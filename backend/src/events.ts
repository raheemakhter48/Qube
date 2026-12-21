import { BadRequestException, Injectable, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { Database } from './database.js';

export const ALLOWED_EVENTS = new Set([
  'impression',
  'play',
  'milestone_50',
  'milestone_90',
  'playback_completed',
  'skip',
  'like',
  'save',
  'repeat',
  'stream_error',
  'interruption',
  'buffering',
]);

export const ALLOWED_SKIP_REASONS = new Set([
  'user',
  'stream_error',
  'interruption',
  'buffering',
]);

function optString(value: unknown, max = 160): string | null {
  if (typeof value !== 'string') return null;
  const trimmed = value.trim().slice(0, max);
  return trimmed.length > 0 ? trimmed : null;
}

function optInt(value: unknown, min = 0, max = 86_400_000): number | null {
  if (typeof value !== 'number' || !Number.isFinite(value)) return null;
  const rounded = Math.round(value);
  if (rounded < min || rounded > max) return null;
  return rounded;
}

@Injectable()
export class EventsService implements OnModuleInit, OnModuleDestroy {
  private pruneTimer: ReturnType<typeof setInterval> | null = null;
  constructor(private readonly db: Database) {}

  onModuleInit() {
    // Run retention cleanup daily (90-day window).
    const dayMs = 24 * 60 * 60 * 1000;
    this.pruneTimer = setInterval(() => {
      void this.pruneExpired(90).catch(() => {});
    }, dayMs);
    this.pruneTimer.unref?.();
    void this.pruneExpired(90).catch(() => {});
  }

  onModuleDestroy() {
    if (this.pruneTimer) {
      clearInterval(this.pruneTimer);
      this.pruneTimer = null;
    }
  }

  /**
   * Idempotently records a versioned v1 playback event.
   * Listener identity is strictly derived from authentication, never from body.
   * Failed streams, interruptions, and buffering are never recorded as user skips.
   */
  async ingest(listener: string, raw: unknown): Promise<{ accepted: boolean; duplicate: boolean; eventId: string }> {
    const body = raw && typeof raw === 'object' && !Array.isArray(raw)
      ? raw as Record<string, unknown>
      : {};

    const eventId = optString(body.event_id ?? body.eventId, 128);
    const sessionId = optString(body.session_id ?? body.sessionId, 128);
    const trackId = optString(body.track_id ?? body.trackId, 200);
    const event = optString(body.event, 48);

    if (!eventId || !sessionId || !trackId || !event || !ALLOWED_EVENTS.has(event)) {
      throw new BadRequestException('Invalid event payload. Required: event_id, session_id, track_id, valid event.');
    }

    const schemaVersion = optString(body.schema_version ?? body.schemaVersion, 16) ?? 'v1';
    const rawSkipReason = optString(body.skip_reason ?? body.skipReason, 32);
    const skipReason = rawSkipReason && ALLOWED_SKIP_REASONS.has(rawSkipReason)
      ? rawSkipReason
      : null;

    // A failed stream, interruption, or buffering event must NEVER count as a skip.
    const isNonSkipFailure =
      event === 'stream_error' ||
      event === 'interruption' ||
      event === 'buffering' ||
      skipReason === 'stream_error' ||
      skipReason === 'interruption' ||
      skipReason === 'buffering';
    const skipped = isNonSkipFailure ? false : (event === 'skip' || body.skipped === true);

    const durationMs = optInt(body.duration_ms ?? body.durationMs);
    const playedMs = optInt(body.played_ms ?? body.playedMs);
    const rawRatio = body.completion_ratio ?? body.completionRatio;
    const completionRatio = typeof rawRatio === 'number' && Number.isFinite(rawRatio)
      ? Math.max(0, Math.min(1, rawRatio))
      : null;

    const liked = typeof body.liked === 'boolean' ? body.liked : null;
    const source = optString(body.source, 64);
    const impressionId = optString(body.impression_id ?? body.impressionId, 128);
    const queuePosition = optInt(body.queue_position ?? body.queuePosition, 0, 10_000);
    const device = optString(body.device, 32);
    const localHour = optInt(body.local_hour ?? body.localHour, 0, 23);
    const language = optString(body.language, 40);
    const modelVersion = optString(body.model_version ?? body.modelVersion, 32) ?? 'v1';

    const rawTime = typeof body.timestamp === 'string' ? Date.parse(body.timestamp) : NaN;
    const occurredAt = Number.isFinite(rawTime) ? new Date(rawTime) : new Date();

    const result = await this.db.pool.query(
      `INSERT INTO playback_events(
         event_id, listener_id, schema_version, session_id, track_id, event,
         duration_ms, played_ms, completion_ratio, liked, skipped, skip_reason,
         source, impression_id, queue_position, device, local_hour, language,
         model_version, occurred_at
       ) VALUES (
         $1, $2, $3, $4, $5, $6,
         $7, $8, $9, $10, $11, $12,
         $13, $14, $15, $16, $17, $18,
         $19, $20
       )
       ON CONFLICT (event_id) DO NOTHING`,
      [
        eventId, listener, schemaVersion, sessionId, trackId, event,
        durationMs, playedMs, completionRatio, liked, skipped, skipReason,
        source, impressionId, queuePosition, device, localHour, language,
        modelVersion, occurredAt,
      ],
    );

    const inserted = (result.rowCount ?? 0) > 0;
    return { accepted: true, duplicate: !inserted, eventId };
  }

  /** Deletes all recorded listening events for the authenticated listener. */
  async resetForListener(listener: string): Promise<{ deleted: number }> {
    const result = await this.db.pool.query(
      'DELETE FROM playback_events WHERE listener_id = $1',
      [listener],
    );
    return { deleted: result.rowCount ?? 0 };
  }

  /** Prunes events older than the configured retention window (default 90 days). */
  async pruneExpired(retentionDays = 90): Promise<{ deleted: number }> {
    const safeDays = Math.max(7, Math.min(365, Math.round(retentionDays)));
    const result = await this.db.pool.query(
      `DELETE FROM playback_events WHERE occurred_at < now() - ($1::text || ' days')::interval`,
      [String(safeDays)],
    );
    return { deleted: result.rowCount ?? 0 };
  }
}
