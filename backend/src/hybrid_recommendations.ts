import { Injectable } from '@nestjs/common';
import { Catalog, Track } from './catalog.js';
import { Database } from './database.js';
import { Library } from './library.js';
import { normalize } from './matching.js';
import { Recommendations } from './recommendations.js';

export interface EventRow {
  listener_id: string;
  track_id: string;
  event: string;
  completion_ratio: number | null;
  skipped: boolean;
  skip_reason: string | null;
  occurred_at: Date;
}

export interface MixPlaylist {
  id: string;
  title: string;
  subtitle: string;
  tracks: Track[];
}

export interface HybridMetrics {
  trainEvents: number;
  holdoutEvents: number;
  evaluatedUsers: number;
  recallAt20: number;
  ndcgAt10: number;
  candidateCoverage: number;
  artistDiversity: number;
  mode: 'hybrid' | 'rule_based_fallback';
}

const VECTOR_DIM = 32;

function primaryArtist(artist: string) {
  return normalize(artist.split(',')[0] ?? artist);
}

function stableHash(token: string): number {
  let hash = 2166136261;
  for (let i = 0; i < token.length; i++) {
    hash ^= token.charCodeAt(i);
    hash = Math.imul(hash, 16777619);
  }
  return Math.abs(hash);
}

/** Builds a normalized content embedding from approved track metadata. */
export function buildContentEmbedding(track: Track): number[] {
  const vec = new Array<number>(VECTOR_DIM).fill(0);
  const tokens = [
    `artist:${primaryArtist(track.artist)}`,
    ...(track.album ? [`album:${normalize(track.album)}`] : []),
    ...normalize(track.title)
      .split(' ')
      .filter((w) => w.length > 2)
      .map((w) => `w:${w}`),
  ];

  for (const token of tokens) {
    const idx = stableHash(token) % (VECTOR_DIM - 4);
    const weight = token.startsWith('artist:') ? 2.0 : token.startsWith('album:') ? 1.2 : 0.6;
    vec[idx] += weight;
  }

  // Duration and release year buckets
  const dur = track.durationSeconds ?? 180;
  vec[VECTOR_DIM - 4] = Math.min(1, dur / 360);
  vec[VECTOR_DIM - 3] = dur < 160 ? 1 : 0;
  vec[VECTOR_DIM - 2] = dur > 270 ? 1 : 0;
  vec[VECTOR_DIM - 1] = track.year ? Math.max(0, Math.min(1, (track.year - 1970) / 60)) : 0.5;

  const norm = Math.sqrt(vec.reduce((sum, v) => sum + v * v, 0));
  return norm > 0 ? vec.map((v) => v / norm) : vec;
}

export function cosineSimilarity(a: number[], b: number[]): number {
  let dot = 0;
  const len = Math.min(a.length, b.length);
  for (let i = 0; i < len; i++) dot += a[i] * b[i];
  return dot;
}

function implicitSignal(row: EventRow): number {
  if (row.skip_reason === 'stream_error' || row.skip_reason === 'interruption' || row.skip_reason === 'buffering') {
    return 0;
  }
  switch (row.event) {
    case 'like': return 10;
    case 'save': return 8;
    case 'repeat': return 7;
    case 'milestone_90':
    case 'playback_completed': return 5;
    case 'milestone_50': return 3;
    case 'play': return 1;
    case 'skip': return row.skipped ? -3 : 0;
    default: return 0;
  }
}

@Injectable()
export class HybridRecommendations {
  constructor(
    private readonly db: Database,
    private readonly catalog: Catalog,
    private readonly library: Library,
    private readonly ruleBased: Recommendations,
  ) {}

  /**
   * Loads authorized Qube listening events (strictly excluding external
   * YTMusic discovery payloads) and splits chronologically (80% train / 20% holdout).
   */
  async buildChronologicalDataset(): Promise<{ train: EventRow[]; holdout: EventRow[] }> {
    const { rows } = await this.db.pool.query<EventRow>(
      `SELECT listener_id, track_id, event, completion_ratio, skipped, skip_reason, occurred_at
       FROM playback_events e
       WHERE source IS DISTINCT FROM 'ytmusic_external'
         AND event NOT IN ('stream_error', 'interruption', 'buffering')
         AND NOT EXISTS (
           SELECT 1 FROM catalog c WHERE c.id = e.track_id AND c.track->>'externalPlaylist' = 'true'
         )
       ORDER BY occurred_at ASC
       LIMIT 50000`,
    );
    const splitIndex = Math.floor(rows.length * 0.8);
    return {
      train: rows.slice(0, splitIndex),
      holdout: rows.slice(splitIndex),
    };
  }

  /**
   * Collaborative co-play/implicit scoring from training events.
   * Returns empty map when data is sparse so callers fall back to Phase 01.
   */
  private collaborativeScores(
    train: EventRow[],
    listener: string,
  ): Map<string, number> {
    const listenerItems = new Map<string, number>();
    const usersByTrack = new Map<string, Set<string>>();
    const tracksByUser = new Map<string, Map<string, number>>();

    for (const row of train) {
      const weight = implicitSignal(row);
      if (weight <= 0) continue;
      if (row.listener_id === listener) {
        listenerItems.set(row.track_id, (listenerItems.get(row.track_id) ?? 0) + weight);
      }
      if (!usersByTrack.has(row.track_id)) usersByTrack.set(row.track_id, new Set());
      usersByTrack.get(row.track_id)!.add(row.listener_id);

      if (!tracksByUser.has(row.listener_id)) tracksByUser.set(row.listener_id, new Map());
      const userMap = tracksByUser.get(row.listener_id)!;
      userMap.set(row.track_id, (userMap.get(row.track_id) ?? 0) + weight);
    }

    const scores = new Map<string, number>();
    if (listenerItems.size === 0) return scores;

    for (const [seedTrackId, seedWeight] of listenerItems) {
      const coUsers = usersByTrack.get(seedTrackId);
      if (!coUsers) continue;
      for (const otherUser of coUsers) {
        if (otherUser === listener) continue;
        const otherTracks = tracksByUser.get(otherUser);
        if (!otherTracks) continue;
        for (const [candId, candWeight] of otherTracks) {
          if (listenerItems.has(candId)) continue;
          const contrib = Math.log1p(seedWeight) * Math.log1p(candWeight);
          scores.set(candId, (scores.get(candId) ?? 0) + contrib);
        }
      }
    }

    const maxScore = Math.max(0, ...scores.values());
    if (maxScore > 0) {
      for (const [k, v] of scores) scores.set(k, v / maxScore);
    }
    return scores;
  }

  /** Hybrid Discover feed: unheard eligible tracks via collaborative + content + fallback. */
  async getDiscover(listener: string | null, limit = 20): Promise<{ tracks: Track[]; mode: 'hybrid' | 'rule_based_fallback' }> {
    const fallback = await this.ruleBased.rankNext(listener, { limit });
    if (!listener) {
      return { tracks: fallback.tracks, mode: 'rule_based_fallback' };
    }

    const { train } = await this.buildChronologicalDataset();
    if (train.length < 10) {
      return { tracks: fallback.tracks, mode: 'rule_based_fallback' };
    }

    const collab = this.collaborativeScores(train, listener);
    const lib = await this.library.get(listener);
    const knownIds = new Set<string>([
      ...lib.likes.map((t) => t.id),
      ...lib.history.map((h) => h.track.id),
    ]);

    const poolMap = new Map<string, Track>();
    for (const t of fallback.tracks) poolMap.set(t.id, t);

    const collabIds = [...collab.keys()].filter((id) => !knownIds.has(id)).slice(0, 30);
    if (collabIds.length > 0) {
      const { rows } = await this.db.pool.query<{ track: Track }>(
        'SELECT track FROM catalog WHERE id = ANY($1::text[])',
        [collabIds],
      );
      for (const { track } of rows) {
        if (track.streamable) poolMap.set(track.id, track);
      }
    }

    const seedEmbeddings = [...lib.likes.slice(0, 5), ...lib.history.slice(0, 5).map((h) => h.track)]
      .map(buildContentEmbedding);

    const scored = [...poolMap.values()]
      .filter((t) => t.streamable && !knownIds.has(t.id))
      .map((track) => {
        const collabScore = collab.get(track.id) ?? 0;
        const emb = buildContentEmbedding(track);
        const contentScore = seedEmbeddings.length > 0
          ? seedEmbeddings.reduce((sum, s) => sum + cosineSimilarity(emb, s), 0) / seedEmbeddings.length
          : 0.4;
        return { track, score: 0.55 * collabScore + 0.45 * contentScore };
      })
      .sort((a, b) => b.score - a.score)
      .slice(0, limit)
      .map((e) => e.track);

    if (scored.length === 0) {
      return { tracks: fallback.tracks, mode: 'rule_based_fallback' };
    }
    return { tracks: scored, mode: collab.size > 0 ? 'hybrid' : 'rule_based_fallback' };
  }

  /** Generates up to 4 artist-clustered Daily Mix playlists. */
  async getDailyMixes(listener: string | null): Promise<{ mixes: MixPlaylist[] }> {
    const lib = listener ? await this.library.get(listener) : null;
    const seeds = lib
      ? [...lib.likes, ...lib.history.map((h) => h.track)]
      : await this.catalog.trending(20).catch(() => []);

    const groups = new Map<string, Track[]>();
    for (const track of seeds) {
      if (!track.streamable) continue;
      const artistKey = primaryArtist(track.artist);
      if (!groups.has(artistKey)) groups.set(artistKey, []);
      const list = groups.get(artistKey)!;
      if (!list.some((t) => t.id === track.id)) list.push(track);
    }

    const sortedGroups = [...groups.entries()]
      .sort((a, b) => b[1].length - a[1].length)
      .slice(0, 4);

    const mixes: MixPlaylist[] = [];
    for (let i = 0; i < sortedGroups.length; i++) {
      const [, artistTracks] = sortedGroups[i];
      const leadArtist = artistTracks[0].artist.split(',')[0].trim();
      const extra = await this.ruleBased.rankNext(listener, {
        seedArtist: leadArtist,
        excludeTrackIds: artistTracks.map((t) => t.id),
        limit: 10,
      });
      const tracks = [...artistTracks, ...extra.tracks].slice(0, 15);
      mixes.push({
        id: `daily-mix-${i + 1}`,
        title: `Daily Mix ${i + 1}`,
        subtitle: `Featuring ${leadArtist} and similar artists`,
        tracks,
      });
    }

    return { mixes };
  }

  /** Song/Artist Radio using content embedding similarity + rule-based fallback. */
  async getRadio(listener: string | null, trackId: string, limit = 15): Promise<{ tracks: Track[] }> {
    const seed = await this.catalog.requireTrack(trackId, listener);
    const seedEmb = buildContentEmbedding(seed);
    const fallback = await this.ruleBased.rankNext(listener, {
      seedArtist: seed.artist.split(',')[0].trim(),
      excludeTrackIds: [seed.id],
      limit: 30,
    });

    const ranked = fallback.tracks
      .filter((t) => t.streamable && t.id !== seed.id)
      .map((track) => ({
        track,
        sim: cosineSimilarity(seedEmb, buildContentEmbedding(track)),
      }))
      .sort((a, b) => b.sim - a.sim)
      .slice(0, limit)
      .map((e) => e.track);

    return { tracks: ranked };
  }

  /** Evaluates Recall@20, NDCG@10, candidate coverage & artist diversity on chronological holdout. */
  async evaluateChronological(): Promise<HybridMetrics> {
    const { train, holdout } = await this.buildChronologicalDataset();
    if (train.length < 5 || holdout.length === 0) {
      return {
        trainEvents: train.length,
        holdoutEvents: holdout.length,
        evaluatedUsers: 0,
        recallAt20: 0,
        ndcgAt10: 0,
        candidateCoverage: 0,
        artistDiversity: 0,
        mode: 'rule_based_fallback',
      };
    }

    const groundTruth = new Map<string, Set<string>>();
    for (const row of holdout) {
      if (implicitSignal(row) <= 0) continue;
      if (!groundTruth.has(row.listener_id)) groundTruth.set(row.listener_id, new Set());
      groundTruth.get(row.listener_id)!.add(row.track_id);
    }

    let recallSum = 0;
    let ndcgSum = 0;
    let diversitySum = 0;
    let evaluated = 0;
    const recommendedIds = new Set<string>();

    for (const [listener, relevant] of groundTruth) {
      if (relevant.size === 0) continue;
      const { tracks } = await this.getDiscover(listener, 20);
      if (tracks.length === 0) continue;

      let hits20 = 0;
      let dcg = 0;
      const artists = new Set<string>();
      for (let i = 0; i < tracks.length; i++) {
        recommendedIds.add(tracks[i].id);
        artists.add(primaryArtist(tracks[i].artist));
        if (relevant.has(tracks[i].id)) {
          hits20++;
          if (i < 10) dcg += 1 / Math.log2(i + 2);
        }
      }
      const idealHits = Math.min(10, relevant.size);
      let idcg = 0;
      for (let i = 0; i < idealHits; i++) idcg += 1 / Math.log2(i + 2);

      recallSum += hits20 / relevant.size;
      ndcgSum += idcg > 0 ? dcg / idcg : 0;
      diversitySum += artists.size / tracks.length;
      evaluated++;
    }

    const { rows: [catCount] } = await this.db.pool.query<{ count: number }>(
      'SELECT count(*)::int AS count FROM catalog',
    );
    const totalCatalog = Math.max(1, catCount?.count ?? 1);

    return {
      trainEvents: train.length,
      holdoutEvents: holdout.length,
      evaluatedUsers: evaluated,
      recallAt20: evaluated > 0 ? Number((recallSum / evaluated).toFixed(4)) : 0,
      ndcgAt10: evaluated > 0 ? Number((ndcgSum / evaluated).toFixed(4)) : 0,
      candidateCoverage: Number((recommendedIds.size / totalCatalog).toFixed(4)),
      artistDiversity: evaluated > 0 ? Number((diversitySum / evaluated).toFixed(4)) : 0,
      mode: evaluated > 0 ? 'hybrid' : 'rule_based_fallback',
    };
  }
}
