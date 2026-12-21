import {
  BadRequestException, Injectable, NotFoundException, OnApplicationBootstrap,
  ServiceUnavailableException,
} from '@nestjs/common';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { Database } from './database.js';
import { matchRecording, normalize, Recording } from './matching.js';

export interface Track extends Recording {
  id: string;
  artwork?: string;
  artistPhoto?: string;
  artistId: string;
  albumId?: string;
  provider: 'audius' | 'licensed' | 'import';
  providerIds: { audius?: string; appleMusic?: string; youtube?: string; spotify?: string };
  streamable: boolean;
  downloadable: boolean;
  unavailable?: boolean;
  externalPlaylist?: boolean;
}

interface StoredTrack extends Track {
  ownerId?: string;
  sources?: Array<{ url: string; kbps: number; extension: string }>;
}

function object(value: unknown): Record<string, unknown> {
  return value && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, unknown> : {};
}

function string(value: unknown, max = 200) {
  return typeof value === 'string' ? value.trim().slice(0, max) : '';
}

function https(value: unknown) {
  try {
    const url = new URL(string(value, 2048));
    if (url.protocol === 'https:' && !url.username && !url.password) return url.href;
  } catch { /* Invalid provider URL. */ }
  return undefined;
}

function key(text: string) {
  return createHash('sha256').update(normalize(text)).digest('hex').slice(0, 24);
}

function audioId(value: unknown) {
  return /^[A-Za-z0-9]{1,32}$/.test(string(value)) ? string(value) : '';
}

export function trackView(value: StoredTrack): Track {
  const { sources: _sources, ownerId: _ownerId, ...publicTrack } = value;
  return publicTrack;
}

const audius = 'https://api.audius.co/v1';

@Injectable()
export class Catalog implements OnApplicationBootstrap {
  private readonly trends = new Map<string, { at: number; tracks: Track[] }>();
  private licensedIds = new Set<string>();
  constructor(private readonly db: Database) {}

  async onApplicationBootstrap() {
    const path = process.env.LICENSED_CATALOG_PATH;
    const entries = path ? JSON.parse(await readFile(path, 'utf8')) as unknown : [];
    if (!Array.isArray(entries)) throw new Error('Licensed catalog must be a JSON array.');
    const tracks = entries.map((entry) => this.licensed(entry));
    this.licensedIds = new Set(tracks.map((track) => track.id));
    await this.db.pool.query(
      `UPDATE catalog SET track = (track - 'sources') ||
        '{"streamable":false,"downloadable":false}'::jsonb
        WHERE left(id, 9) = 'licensed:' AND NOT (id = ANY($1::text[]))`,
      [[...this.licensedIds]],
    );
    await this.save(tracks);
  }

  private licensed(value: unknown): StoredTrack {
    const entry = object(value);
    const id = string(entry.id);
    const title = string(entry.title);
    const artist = string(entry.artist);
    const album = string(entry.album);
    const durationSeconds = Number(entry.durationSeconds);
    if (!/^[A-Za-z0-9_-]{1,100}$/.test(id) || !title || !artist ||
        !Number.isFinite(durationSeconds) || durationSeconds <= 0) {
      throw new Error('Invalid licensed track metadata.');
    }
    const rawSources = Array.isArray(entry.sources) ? entry.sources : [];
    const sources = rawSources.map((source: unknown) => {
      const value = object(source);
      const url = https(value.url);
      const kbps = Number(value.kbps);
      const extension = string(value.extension);
      if (!url || !Number.isFinite(kbps) || kbps <= 0 ||
          !['mp3', 'm4a', 'aac', 'opus'].includes(extension)) {
        throw new Error('Invalid licensed audio source.');
      }
      return { url, kbps, extension };
    });
    return {
      id: 'licensed:' + id, title, artist, artistId: key(artist), durationSeconds,
      album: album || undefined, albumId: album ? key(artist + ' ' + album) : undefined,
      artwork: https(entry.artwork), artistPhoto: https(entry.artistPhoto),
      isrc: string(entry.isrc, 20) || undefined,
      year: Number.isInteger(entry.year) ? Number(entry.year) : undefined,
      provider: 'licensed', providerIds: {}, sources,
      streamable: sources.length > 0, downloadable: entry.downloadable === true,
    };
  }

  private audiusTrack(value: unknown): StoredTrack | null {
    const item = object(value);
    const owner = object(item.user);
    const id = audioId(item.id);
    const title = string(item.title);
    const artist = string(owner.name);
    if (!id || !title || !artist) return null;
    const art = object(item.artwork);
    const photo = object(owner.profile_picture);
    const rawDuration = Number(item.duration);
    return {
      id: 'audius:' + id, title, artist, artistId: key(artist),
      durationSeconds: Number.isFinite(rawDuration) ? rawDuration : undefined,
      artwork: https(art['480x480'] ?? art['150x150'] ?? art['1000x1000']),
      artistPhoto: https(photo['480x480'] ?? photo['150x150']),
      isrc: string(item.isrc, 20) || undefined,
      provider: 'audius', providerIds: { audius: id },
      streamable: item.is_streamable !== false && item.is_stream_gated !== true &&
        object(item.access).stream !== false, downloadable: false,
    };
  }

  private async audiusData(path: string, params: Record<string, string> = {}) {
    const url = new URL(audius + path);
    url.search = new URLSearchParams({ app_name: 'Qube', ...params }).toString();
    const apiKey = process.env.AUDIUS_API_KEY;
    const response = await fetch(url, {
      signal: AbortSignal.timeout(5000),
      headers: apiKey ? { Authorization: 'Bearer ' + apiKey } : {},
    }).catch(() => null);
    if (!response?.ok) throw new ServiceUnavailableException('Audius is temporarily unavailable.');
    return object(await response.json())['data'];
  }

  async save(tracks: StoredTrack[]) {
    if (!tracks.length) return;
    const unique = [...new Map(tracks.map((track) => [track.id, track])).values()];
    await this.db.pool.query(
      `INSERT INTO catalog(id, track)
       SELECT item->>'id', item FROM jsonb_array_elements($1::jsonb) AS t(item)
       ON CONFLICT (id) DO UPDATE SET track = EXCLUDED.track, updated_at = now()`,
      [JSON.stringify(unique)],
    );
  }

  private async queryCatalog(field: 'artistId' | 'albumId', value: string) {
    const { rows } = await this.db.pool.query<{ track: StoredTrack }>(
      "SELECT track FROM catalog WHERE track->>($1::text) = $2 AND NOT (track ? 'ownerId') ORDER BY track->>'title' LIMIT 100",
      [field, value],
    );
    const tracks = rows.map(({ track }) => trackView(track));
    if (!tracks.length) throw new NotFoundException('Metadata is unavailable.');
    return tracks;
  }

  artist(id: string) { return this.queryCatalog('artistId', id); }
  album(id: string) { return this.queryCatalog('albumId', id); }

  async find(id: string): Promise<StoredTrack | null> {
    const { rows } = await this.db.pool.query<{ track: StoredTrack }>(
      'SELECT track FROM catalog WHERE id = $1', [id],
    );
    return rows[0]?.track ?? null;
  }

  async requireTrack(id: string, listener?: string | null) {
    const saved = await this.find(id);
    if (saved) {
      if (saved.ownerId && saved.ownerId !== listener) {
        throw new NotFoundException('Track not found.');
      }
      return saved;
    }
    const externalId = id.startsWith('audius:') ? audioId(id.slice(7)) : '';
    if (externalId) {
      const track = this.audiusTrack(await this.audiusData('/tracks/' + externalId));
      if (track?.id === id) {
        await this.save([track]);
        return track;
      }
    }
    throw new NotFoundException('Track not found.');
  }

  async search(q: string, limit = 20, offset = 0) {
    const query = string(q, 120);
    if (!query || !normalize(query)) return [];
    const { rows } = await this.db.pool.query<{ track: StoredTrack }>(
      `SELECT track FROM catalog WHERE left(id, 9) = 'licensed:' AND track->>'streamable' = 'true'
        AND strpos(lower(concat_ws(' ', track->>'title', track->>'artist', track->>'album')), lower($1)) > 0
        ORDER BY track->>'title' LIMIT $2`,
      [query, offset + limit],
    );
    const licensed = rows.map(({ track }) => track);
    let remote: StoredTrack[] = [];
    const remoteLimit = limit - Math.max(0, licensed.length - offset);
    if (remoteLimit > 0) {
      try {
        const data = await this.audiusData('/tracks/search', {
          query, limit: String(remoteLimit), offset: String(Math.max(0, offset - licensed.length)),
        });
        remote = Array.isArray(data)
          ? data.map((item) => this.audiusTrack(item)).filter((item) => item !== null)
          : [];
      } catch (error) {
        if (licensed.length <= offset) throw error;
      }
    }
    await this.save(remote);
    return [...licensed.slice(offset), ...remote].slice(0, limit).map(trackView);
  }

  async trending(limit = 20) {
    const cacheKey = String(limit);
    const cache = this.trends.get(cacheKey);
    if (cache && Date.now() - cache.at < 120000) return cache.tracks;
    const data = await this.audiusData('/tracks/trending', { limit: String(limit) });
    const tracks = Array.isArray(data)
      ? data.map((item) => this.audiusTrack(item)).filter((item) => item !== null)
      : [];
    await this.save(tracks);
    const view = tracks.map(trackView);
    this.trends.set(cacheKey, { at: Date.now(), tracks: view });
    return view;
  }

  async resolve(id: string, mode: 'stream' | 'download', listener?: string | null) {
    let track = await this.requireTrack(id, listener);
    if (track.unavailable) throw new NotFoundException('This playlist entry is unavailable.');
    if (track.provider === 'import') {
      const candidates = await this.search(track.title);
      const eligible = candidates.filter((candidate) =>
        mode === 'download' ? candidate.downloadable : candidate.streamable);
      const matched = matchRecording(track, eligible);
      if (!matched) throw new NotFoundException('No confident playable recording was found.');
      track = await this.requireTrack(matched.id);
    }
    if (track.provider === 'licensed' && this.licensedIds.has(track.id) &&
        track.streamable && (mode === 'stream' || track.downloadable)) {
      return { trackId: track.id, provider: track.provider, sources: track.sources ?? [] };
    }
    if (track.provider === 'audius' && mode === 'stream') {
      const id = track.providerIds.audius!;
      const current = this.audiusTrack(await this.audiusData('/tracks/' + id));
      if (current?.providerIds.audius === id && current.streamable) {
        return { trackId: track.id, provider: 'audius', sources: [
          { url: audius + '/tracks/' + id + '/stream?app_name=Qube', kbps: 0, extension: 'mp3' },
        ] };
      }
    }
    throw new NotFoundException('This recording is unavailable for ' + mode + '.');
  }

  imported(input: unknown, ownerId: string, externalSource?: string): StoredTrack {
    const row = object(input);
    const title = string(row.title);
    const artist = string(row.artist);
    if (!title || !artist) throw new BadRequestException('Every imported track needs a title and artist.');
    const album = string(row.album);
    const isrc = string(row.isrc, 20).toUpperCase().replace(/[^A-Z0-9]/g, '');
    const duration = Number(row.durationSeconds);
    const links = object(row.providerIds);
    const providerIds: Track['providerIds'] = {};
    for (const provider of ['audius', 'appleMusic', 'youtube', 'spotify'] as const) {
      const value = string(links[provider], 80);
      if (/^[A-Za-z0-9_-]+$/.test(value)) providerIds[provider] = value;
    }
    return {
      id: 'import:' + key([ownerId, title, artist, album, isrc, Number.isFinite(duration) ? duration : '',
        ...(externalSource ? [externalSource, providerIds.youtube, providerIds.spotify] : []),
      ].join(' ')),
      title, artist, ownerId, artistId: key(artist), album: album || undefined,
      albumId: album ? key(artist + ' ' + album) : undefined,
      durationSeconds: Number.isFinite(duration) && duration > 0 ? duration : undefined,
      isrc: isrc.length === 12 ? isrc : undefined,
      provider: 'import', providerIds, streamable: false, downloadable: false,
      ...(externalSource ? { externalPlaylist: true, unavailable: row.unavailable === true,
        artwork: https(row.artwork) } : {}),
    };
  }
}
