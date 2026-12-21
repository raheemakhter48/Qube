import { BadRequestException, Injectable } from '@nestjs/common';
import { Catalog, Track } from './catalog.js';
import { Database } from './database.js';
import { Library } from './library.js';
import { normalize } from './matching.js';

export type FeedbackType =
  | 'play'
  | 'complete_50'
  | 'complete_90'
  | 'repeat'
  | 'save'
  | 'like'
  | 'skip_early'
  | 'skip_mid'
  | 'dislike'
  | 'block_artist';

export interface TasteProfile {
  languages: string[];
  genres: string[];
  favoriteArtists: string[];
  blockedArtists: string[];
  dislikedTrackIds: string[];
  longTermWeights: Record<string, number>;
  sessionWeights: Record<string, number>;
}

const SHORT_TERM_ALPHA = 0.30;
const LONG_TERM_ALPHA = 0.02;

const REWARD_WEIGHTS: Record<FeedbackType, number> = {
  play: 1,
  complete_50: 3,
  complete_90: 5,
  repeat: 7,
  save: 8,
  like: 10,
  skip_early: -6,
  skip_mid: -3,
  dislike: -10,
  block_artist: -10,
};

function clamp01(value: number) {
  return Math.max(0, Math.min(1, value));
}

function cleanStringList(input: unknown, maxItems = 40): string[] {
  if (!Array.isArray(input)) return [];
  return [...new Set(
    input
      .filter((item): item is string => typeof item === 'string')
      .map((item) => item.trim().slice(0, 80))
      .filter(Boolean),
  )].slice(0, maxItems);
}

function primaryArtist(artist: string) {
  return normalize(artist.split(',')[0] ?? artist);
}

function updateEma(
  current: Record<string, number>,
  features: string[],
  alpha: number,
  reward: number,
): Record<string, number> {
  const signal = clamp01((reward + 10) / 20);
  const next = { ...current };
  for (const key of features) {
    if (!key) continue;
    const prev = typeof next[key] === 'number' ? next[key] : 0;
    next[key] = Number(((1 - alpha) * prev + alpha * signal).toFixed(4));
  }
  return next;
}

@Injectable()
export class Recommendations {
  constructor(
    private readonly db: Database,
    private readonly catalog: Catalog,
    private readonly library: Library,
  ) {}

  async getProfile(listener: string): Promise<TasteProfile> {
    const { rows: [row] } = await this.db.pool.query<{
      languages: string[];
      genres: string[];
      favorite_artists: string[];
      blocked_artists: string[];
      disliked_track_ids: string[];
      long_term_weights: Record<string, number>;
      session_weights: Record<string, number>;
    }>('SELECT * FROM taste_profiles WHERE listener_id = $1', [listener]);

    if (!row) {
      return {
        languages: [],
        genres: [],
        favoriteArtists: [],
        blockedArtists: [],
        dislikedTrackIds: [],
        longTermWeights: {},
        sessionWeights: {},
      };
    }

    return {
      languages: row.languages ?? [],
      genres: row.genres ?? [],
      favoriteArtists: row.favorite_artists ?? [],
      blockedArtists: row.blocked_artists ?? [],
      dislikedTrackIds: row.disliked_track_ids ?? [],
      longTermWeights: row.long_term_weights ?? {},
      sessionWeights: row.session_weights ?? {},
    };
  }

  async savePreferences(listener: string, body: unknown): Promise<TasteProfile> {
    const input = body && typeof body === 'object' ? body as Record<string, unknown> : {};
    const existing = await this.getProfile(listener);
    const updated: TasteProfile = {
      ...existing,
      languages: input.languages !== undefined
        ? cleanStringList(input.languages)
        : existing.languages,
      genres: input.genres !== undefined
        ? cleanStringList(input.genres)
        : existing.genres,
      favoriteArtists: input.favoriteArtists !== undefined
        ? cleanStringList(input.favoriteArtists)
        : existing.favoriteArtists,
      blockedArtists: input.blockedArtists !== undefined
        ? cleanStringList(input.blockedArtists)
        : existing.blockedArtists,
    };
    await this.persistProfile(listener, updated);
    return updated;
  }

  async recordFeedback(
    listener: string,
    body: {
      trackId?: unknown;
      type?: unknown;
      artist?: unknown;
      language?: unknown;
      genre?: unknown;
    } | undefined,
  ): Promise<TasteProfile> {
    const type = typeof body?.type === 'string' ? body.type as FeedbackType : null;
    if (!type || !(type in REWARD_WEIGHTS)) {
      throw new BadRequestException('Invalid feedback type.');
    }
    const trackId = typeof body?.trackId === 'string' ? body.trackId.trim().slice(0, 160) : '';
    const artist = typeof body?.artist === 'string' ? body.artist.trim().slice(0, 120) : '';
    const language = typeof body?.language === 'string' ? body.language.trim().slice(0, 40) : '';
    const genre = typeof body?.genre === 'string' ? body.genre.trim().slice(0, 40) : '';

    const profile = await this.getProfile(listener);
    const reward = REWARD_WEIGHTS[type];

    const featureKeys: string[] = [];
    if (artist) featureKeys.push(`artist:${primaryArtist(artist)}`);
    if (language) featureKeys.push(`lang:${normalize(language)}`);
    if (genre) featureKeys.push(`genre:${normalize(genre)}`);

    const sessionWeights = updateEma(profile.sessionWeights, featureKeys, SHORT_TERM_ALPHA, reward);
    const longTermWeights = updateEma(profile.longTermWeights, featureKeys, LONG_TERM_ALPHA, reward);

    const disliked = new Set(profile.dislikedTrackIds);
    if (type === 'dislike' && trackId) disliked.add(trackId);
    if (type === 'like' && trackId) disliked.delete(trackId);

    const blocked = new Set(profile.blockedArtists.map(normalize));
    const blockedArtists = [...profile.blockedArtists];
    if (type === 'block_artist' && artist) {
      const normalized = primaryArtist(artist);
      if (normalized && !blocked.has(normalized)) {
        blockedArtists.push(artist.split(',')[0].trim());
      }
    }

    const updated: TasteProfile = {
      ...profile,
      dislikedTrackIds: [...disliked].slice(-500),
      blockedArtists: blockedArtists.slice(0, 100),
      longTermWeights,
      sessionWeights,
    };
    await this.persistProfile(listener, updated);
    return updated;
  }

  async resetProfile(listener: string): Promise<{ reset: true }> {
    await this.db.pool.query('DELETE FROM taste_profiles WHERE listener_id = $1', [listener]);
    return { reset: true };
  }

  /**
   * Computes ranked next-track candidates using the blueprint MVP formula:
   *   S = 0.30U + 0.25C + 0.20A + 0.10M + 0.10T + 0.05N - P
   */
  async rankNext(
    listener: string | null,
    options: {
      seedArtist?: string;
      excludeTrackIds?: string[];
      mood?: string;
      localHour?: number;
      limit?: number;
    } = {},
  ): Promise<{ tracks: Track[]; latencyMs: number }> {
    const started = Date.now();
    const limit = Math.max(1, Math.min(30, options.limit ?? 15));
    const profile = listener ? await this.getProfile(listener) : null;
    const libraryState = listener ? await this.library.get(listener) : null;

    const recentIds = new Set<string>(options.excludeTrackIds ?? []);
    const recentArtistCounts = new Map<string, number>();
    if (libraryState) {
      for (const item of libraryState.history.slice(0, 12)) {
        recentIds.add(item.track.id);
        const key = primaryArtist(item.track.artist);
        recentArtistCounts.set(key, (recentArtistCounts.get(key) ?? 0) + 1);
      }
    }

    const blockedSet = new Set((profile?.blockedArtists ?? []).map(primaryArtist));
    const dislikedSet = new Set(profile?.dislikedTrackIds ?? []);
    const favoriteArtistSet = new Set([
      ...(profile?.favoriteArtists ?? []).map(primaryArtist),
      ...(libraryState?.likes ?? []).map((t) => primaryArtist(t.artist)),
    ]);

    const seed = options.seedArtist ||
      libraryState?.history[0]?.track.artist ||
      libraryState?.likes[0]?.artist ||
      profile?.favoriteArtists[0] ||
      profile?.languages[0];

    const [seedTracks, trendingTracks] = await Promise.all([
      seed ? this.catalog.search(seed, 20).catch(() => []) : [],
      this.catalog.trending(30).catch(() => []),
    ]);

    const candidates = new Map<string, Track>();
    for (const track of [...seedTracks, ...trendingTracks]) {
      if (!track.streamable) continue;
      if (blockedSet.has(primaryArtist(track.artist))) continue;
      if (dislikedSet.has(track.id)) continue;
      if (recentIds.has(track.id)) continue;
      candidates.set(track.id, track);
    }

    const hour = typeof options.localHour === 'number' ? options.localHour : new Date().getHours();
    const isNight = hour >= 22 || hour <= 5;
    const moodKey = options.mood ? normalize(options.mood) : '';

    const scored = [...candidates.values()].map((track) => {
      const artistKey = primaryArtist(track.artist);
      const uLong = clamp01(profile?.longTermWeights[`artist:${artistKey}`] ?? 0);
      const cSession = clamp01(profile?.sessionWeights[`artist:${artistKey}`] ?? 0);
      const aPref = favoriteArtistSet.has(artistKey) ? 1 : 0.2;
      const titleNorm = normalize(track.title);
      const moodCompat = moodKey
        ? (titleNorm.includes(moodKey) ? 1 : 0.5)
        : 0.5;
      const timeCompat = isNight
        ? (titleNorm.includes('acoustic') || titleNorm.includes('lofi') || titleNorm.includes('slowed') ? 0.9 : 0.5)
        : 0.6;
      const novelty = (recentArtistCounts.get(artistKey) ?? 0) === 0 ? 1 : 0.25;
      const repeatPenalty = Math.min(0.4, (recentArtistCounts.get(artistKey) ?? 0) * 0.12);

      const score =
        0.30 * uLong +
        0.25 * cSession +
        0.20 * aPref +
        0.10 * moodCompat +
        0.10 * timeCompat +
        0.05 * novelty -
        repeatPenalty;

      return { track, score };
    }).sort((a, b) => b.score - a.score);

    // Diversity guard: avoid >2 consecutive tracks from the same primary artist
    const result: Track[] = [];
    const overflow: Track[] = [];
    for (const entry of scored) {
      const artistKey = primaryArtist(entry.track.artist);
      const tail = result.slice(-2);
      if (tail.length === 2 && tail.every((t) => primaryArtist(t.artist) === artistKey)) {
        overflow.push(entry.track);
      } else {
        result.push(entry.track);
      }
      if (result.length >= limit) break;
    }
    for (const track of overflow) {
      if (result.length >= limit) break;
      result.push(track);
    }

    return { tracks: result, latencyMs: Date.now() - started };
  }

  private async persistProfile(listener: string, profile: TasteProfile) {
    await this.db.pool.query(
      `INSERT INTO taste_profiles(
         listener_id, languages, genres, favorite_artists, blocked_artists,
         disliked_track_ids, long_term_weights, session_weights, updated_at
       ) VALUES ($1, $2, $3, $4, $5, $6, $7::jsonb, $8::jsonb, now())
       ON CONFLICT (listener_id) DO UPDATE SET
         languages = EXCLUDED.languages,
         genres = EXCLUDED.genres,
         favorite_artists = EXCLUDED.favorite_artists,
         blocked_artists = EXCLUDED.blocked_artists,
         disliked_track_ids = EXCLUDED.disliked_track_ids,
         long_term_weights = EXCLUDED.long_term_weights,
         session_weights = EXCLUDED.session_weights,
         updated_at = now()`,
      [
        listener,
        profile.languages,
        profile.genres,
        profile.favoriteArtists,
        profile.blockedArtists,
        profile.dislikedTrackIds,
        JSON.stringify(profile.longTermWeights),
        JSON.stringify(profile.sessionWeights),
      ],
    );
  }
}
