import {
  BadRequestException, Body, Controller, Delete, Get, Headers, HttpException, Ip,
  NotFoundException, Param, Post, Put, Query, ServiceUnavailableException,
} from '@nestjs/common';
import { Accounts } from './accounts.js';
import { Database } from './database.js';
import { Catalog, trackView } from './catalog.js';
import { EventsService } from './events.js';
import { buildContentEmbedding } from './hybrid_recommendations.js';
import { HybridRecommendations } from './hybrid_recommendations.js';
import { ImportedMatching } from './imported_matching.js';
import { csvLikedSongsKey, Library } from './library.js';
import { MlGateway } from './ml_gateway.js';
import { readPlaylistLink } from './playlist_sources.js';
import { Recommendations } from './recommendations.js';

function text(input: unknown, max = 160) {
  if (typeof input !== 'string' || !input.trim() || input.trim().length > max) {
    throw new BadRequestException('A valid text value is required.');
  }
  return input.trim();
}

function count(value: string | undefined, fallback: number, min: number, max: number) {
  if (value === undefined) return fallback;
  if (!/^\d+$/.test(value) || Number(value) < min || Number(value) > max) {
    throw new BadRequestException('Pagination value is out of range.');
  }
  return Number(value);
}

let nextMetadataCall = 0;
const authAttempts = new Map<string, { count: number; expiry: number }>();
const activePlaylistImports = new Set<string>();

function limitAuth(ip: string) {
  const now = Date.now();
  for (const [address, state] of authAttempts) {
    if (state.expiry <= now) authAttempts.delete(address);
  }
  const state = authAttempts.get(ip);
  if (state ? state.count >= 10 : authAttempts.size >= 4000) {
    throw new HttpException('Try signing in again in a minute.', 429);
  }
  if (state) state.count++;
  else authAttempts.set(ip, { count: 1, expiry: now + 60000 });
}

@Controller('api')
export class ApiController {
  constructor(
    private readonly accounts: Accounts,
    private readonly catalog: Catalog,
    private readonly library: Library,
    private readonly db: Database,
    private readonly recommendationsService: Recommendations,
    private readonly eventsService: EventsService,
    private readonly hybridService: HybridRecommendations,
    private readonly mlGateway: MlGateway,
    private readonly importedMatching: ImportedMatching,
  ) {}

  @Get('health') health() { return { status: 'ok' }; }

  @Get('web-vault') async getWebVault(@Headers('authorization') authorization?: string) {
    const id = await this.accounts.requireListener(authorization);
    const { rows } = await this.db.pool.query(
      'SELECT envelope, revision FROM web_vaults WHERE listener_id = $1', [id],
    );
    return rows[0] ?? { envelope: null, revision: 0 };
  }

  @Put('web-vault') async saveWebVault(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: {
      revision?: number;
      envelope?: { version?: number; salt?: string; iv?: string; ciphertext?: string };
    } | undefined,
  ) {
    const id = await this.accounts.requireListener(authorization);
    const revision = body?.revision;
    const envelope = body?.envelope;
    if (typeof revision !== 'number' || !Number.isInteger(revision) ||
        revision < 0 || revision >= 2147483647 ||
        envelope?.version !== 1 ||
        typeof envelope.salt !== 'string' || !/^[A-Za-z0-9+/]{22}==$/.test(envelope.salt) ||
        typeof envelope.iv !== 'string' || !/^[A-Za-z0-9+/]{16}$/.test(envelope.iv) ||
        typeof envelope.ciphertext !== 'string' || envelope.ciphertext.length < 24 ||
        envelope.ciphertext.length > 240000 || envelope.ciphertext.length % 4 !== 0 ||
        !/^[A-Za-z0-9+/]+={0,2}$/.test(envelope.ciphertext)) {
      throw new BadRequestException('Invalid encrypted library.');
    }
    const data = { version: 1, salt: envelope.salt, iv: envelope.iv, ciphertext: envelope.ciphertext };
    const result = revision === 0
      ? await this.db.pool.query(
        'INSERT INTO web_vaults(listener_id, envelope) VALUES ($1, $2) ON CONFLICT DO NOTHING RETURNING revision',
        [id, data],
      )
      : await this.db.pool.query(
        'UPDATE web_vaults SET envelope = $2, revision = revision + 1 WHERE listener_id = $1 AND revision = $3 RETURNING revision',
        [id, data, revision],
      );
    if (!result.rows.length) throw new HttpException('Library changed. Lock and unlock, then retry.', 409);
    return result.rows[0];
  }

  @Post('auth/register') register(@Ip() ip: string, @Body() body: unknown) {
    limitAuth(ip);
    return this.accounts.register(body);
  }

  @Post('auth/login') login(@Ip() ip: string, @Body() body: unknown) {
    limitAuth(ip);
    return this.accounts.login(body);
  }

  @Post('auth/logout') logout(@Headers('authorization') authorization?: string) {
    return this.accounts.logout(authorization);
  }

  @Get('search') async search(
    @Query('q') query?: string, @Query('limit') limit?: string, @Query('offset') offset?: string,
  ) {
    if (!query) return { tracks: [] };
    return { tracks: await this.catalog.search(
      text(query, 120), count(limit, 20, 1, 50), count(offset, 0, 0, 500),
    ) };
  }

  @Get('trending') async trending() {
    return { tracks: await this.catalog.trending() };
  }

  @Get('tracks/:id') async track(
    @Param('id') id: string, @Headers('authorization') authorization?: string,
  ) {
    const listener = authorization ? await this.accounts.requireListener(authorization) : null;
    return { track: trackView(await this.catalog.requireTrack(text(id), listener)) };
  }

  @Get('artists/:id') async artist(@Param('id') id: string) {
    const tracks = await this.catalog.artist(text(id));
    const first = tracks[0];
    return { id, name: first.artist, photo: first.artistPhoto, tracks };
  }

  @Get('albums/:id') async album(@Param('id') id: string) {
    const tracks = await this.catalog.album(text(id));
    const first = tracks[0];
    return { id, title: first.album, artist: first.artist, artwork: first.artwork, tracks };
  }

  @Get('recommendations') async recommendations(
    @Headers('authorization') authorization?: string, @Query('artist') artist?: string,
  ) {
    const listener = authorization ? await this.accounts.requireListener(authorization) : null;
    const ranked = await this.recommendationsService.rankNext(listener, {
      seedArtist: artist ? text(artist, 120) : undefined,
      limit: 20,
    });
    return { tracks: ranked.tracks, latencyMs: ranked.latencyMs };
  }

  @Post('recommendations/next') async nextRecommendations(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: {
      seedArtist?: unknown;
      excludeTrackIds?: unknown;
      mood?: unknown;
      localHour?: unknown;
      limit?: unknown;
    } | undefined,
  ) {
    const listener = authorization ? await this.accounts.requireListener(authorization) : null;
    const excludeTrackIds = Array.isArray(body?.excludeTrackIds)
      ? body.excludeTrackIds.filter((id): id is string => typeof id === 'string').slice(0, 200)
      : undefined;
    const limit = typeof body?.limit === 'number' ? body.limit : 15;
    const baseline = await this.recommendationsService.rankNext(listener, {
      seedArtist: typeof body?.seedArtist === 'string' ? body.seedArtist.trim().slice(0, 120) : undefined,
      excludeTrackIds,
      mood: typeof body?.mood === 'string' ? body.mood.trim().slice(0, 40) : undefined,
      localHour: typeof body?.localHour === 'number' ? body.localHour : undefined,
      limit,
    });
    if (this.mlGateway.configured && baseline.tracks.length > 0) {
      const ml = await this.mlGateway.rankNext({
        userEmbedding: [],
        historyEmbeddings: [],
        candidateIds: baseline.tracks.map((t) => t.id),
        candidateEmbeddings: baseline.tracks.map(buildContentEmbedding),
        limit,
      });
      if (ml && !ml.fallbackUsed && ml.trackIds.length > 0) {
        const byId = new Map(baseline.tracks.map((t) => [t.id, t]));
        const reranked = ml.trackIds.map((id) => byId.get(id)).filter((t): t is NonNullable<typeof t> => Boolean(t));
        if (reranked.length > 0) {
          return {
            tracks: reranked,
            latencyMs: ml.latencyMs,
            modelVersion: ml.modelVersion,
            fallbackUsed: false,
          };
        }
      }
    }
    return { ...baseline, modelVersion: 'rule_based_v1', fallbackUsed: true };
  }

  @Get('profile/taste') async tasteProfile(
    @Headers('authorization') authorization?: string,
  ) {
    return this.recommendationsService.getProfile(
      await this.accounts.requireListener(authorization),
    );
  }

  @Put('profile/preferences') async saveTastePreferences(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: unknown,
  ) {
    return this.recommendationsService.savePreferences(
      await this.accounts.requireListener(authorization),
      body,
    );
  }

  @Post('feedback') async feedback(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: {
      trackId?: unknown;
      type?: unknown;
      artist?: unknown;
      language?: unknown;
      genre?: unknown;
    } | undefined,
  ) {
    return this.recommendationsService.recordFeedback(
      await this.accounts.requireListener(authorization),
      body,
    );
  }

  @Post('profile/reset') async resetTasteProfile(
    @Headers('authorization') authorization?: string,
  ) {
    return this.recommendationsService.resetProfile(
      await this.accounts.requireListener(authorization),
    );
  }

  @Post('events') async recordEvent(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: unknown,
  ) {
    const listener = await this.accounts.requireListener(authorization);
    return this.eventsService.ingest(listener, body);
  }

  @Delete('events') async deleteEvents(
    @Headers('authorization') authorization?: string,
  ) {
    const listener = await this.accounts.requireListener(authorization);
    return this.eventsService.resetForListener(listener);
  }

  @Get('mixes/daily') async dailyMixes(
    @Headers('authorization') authorization?: string,
  ) {
    const listener = authorization ? await this.accounts.requireListener(authorization) : null;
    return this.hybridService.getDailyMixes(listener);
  }

  @Get('mixes/discover') async discoverMix(
    @Headers('authorization') authorization?: string,
    @Query('limit') limit?: string,
  ) {
    const listener = authorization ? await this.accounts.requireListener(authorization) : null;
    return this.hybridService.getDiscover(listener, count(limit, 20, 1, 50));
  }

  @Get('radio/:trackId') async radio(
    @Param('trackId') trackId: string,
    @Headers('authorization') authorization?: string,
    @Query('limit') limit?: string,
  ) {
    const listener = authorization ? await this.accounts.requireListener(authorization) : null;
    return this.hybridService.getRadio(listener, text(trackId), count(limit, 15, 1, 50));
  }

  @Get('internal/models/metrics') async modelMetrics(
    @Headers('authorization') authorization?: string,
  ) {
    await this.accounts.requireListener(authorization);
    return this.hybridService.evaluateChronological();
  }

  @Get('home') async home(
    @Headers('authorization') authorization?: string, @Query('artist') artist?: string,
  ) {
    const listener = authorization ? await this.accounts.requireListener(authorization) : null;
    const [ranked, library, trending] = await Promise.all([
      this.recommendationsService.rankNext(listener, {
        seedArtist: artist ? text(artist, 120) : undefined,
        limit: 20,
      }),
      listener ? this.library.get(listener) : null,
      this.catalog.trending().catch(() => []),
    ]);
    return {
      recommendations: ranked.tracks,
      latencyMs: ranked.latencyMs,
      trending,
      recent: library?.history ?? [],
    };
  }

  @Post('playback/resolve') async resolve(
    @Body() body: { trackId?: unknown; mode?: unknown } | undefined,
    @Headers('authorization') authorization?: string,
  ) {
    const mode = body?.mode ?? 'stream';
    if (mode !== 'stream' && mode !== 'download') throw new BadRequestException('Invalid playback mode.');
    const listener = authorization ? await this.accounts.requireListener(authorization) : null;
    return this.catalog.resolve(text(body?.trackId), mode, listener);
  }

  @Get('playback/:id') async playback(
    @Param('id') id: string, @Headers('authorization') authorization?: string,
  ) {
    const listener = authorization ? await this.accounts.requireListener(authorization) : null;
    return this.catalog.resolve(text(id), 'stream', listener);
  }

  @Get('library') async getLibrary(@Headers('authorization') authorization?: string) {
    return this.library.get(await this.accounts.requireListener(authorization));
  }

  @Post('likes') async like(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: { trackId?: unknown; track?: unknown; liked?: unknown } | undefined,
  ) {
    if (typeof body?.liked !== 'boolean') throw new BadRequestException('liked must be a boolean.');
    const listener = await this.accounts.requireListener(authorization);
    return body.trackId === undefined && body.track !== undefined
      ? this.library.likeImported(listener, body.track, body.liked)
      : this.library.like(listener, text(body.trackId), body.liked);
  }

  @Post('history') async history(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: { trackId?: unknown } | undefined,
  ) {
    return this.library.record(await this.accounts.requireListener(authorization), text(body?.trackId));
  }

  @Get('queue') async queue(@Headers('authorization') authorization?: string) {
    return this.library.queue(await this.accounts.requireListener(authorization));
  }

  @Put('queue') async saveQueue(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: { trackIds?: unknown; currentIndex?: unknown } | undefined,
  ) {
    if (!Array.isArray(body?.trackIds) || body.trackIds.length > 500 ||
        typeof body.currentIndex !== 'number') throw new BadRequestException('Invalid queue.');
    return this.library.saveQueue(
      await this.accounts.requireListener(authorization),
      body.trackIds.map((id) => text(id)),
      body.currentIndex,
    );
  }

  @Get('library/imported-likes') async importedLikes(
    @Headers('authorization') authorization: string | undefined,
  ) {
    const listener = await this.accounts.requireListener(authorization);
    const [playlist, matching] = await Promise.all([
      this.library.getCsvLikedSongs(listener),
      this.importedMatching.snapshot(listener),
    ]);
    return { playlist, matching };
  }

  @Put('library/imported-likes/matching') async setImportedMatching(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: { enabled?: unknown } | undefined,
  ) {
    const listener = await this.accounts.requireListener(authorization);
    if (typeof body?.enabled !== 'boolean') throw new BadRequestException('Choose whether matching should run.');
    await this.importedMatching.setEnabled(listener, body.enabled);
    return this.importedMatching.snapshot(listener);
  }

  @Put('library/imported-likes') async publishImportedLikes(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: { tracks?: unknown } | undefined,
  ) {
    const listener = await this.accounts.requireListener(authorization);
    if (!Array.isArray(body?.tracks) || body.tracks.length === 0) {
      throw new BadRequestException('Import at least one liked song before adding it to the app.');
    }
    const saved = await this.library.import(
      listener, 'Imported Liked Songs', body.tracks, csvLikedSongsKey, true,
    );
    return { id: saved.id, count: saved.trackIds.length };
  }

  @Post('library/import-link') async importLink(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: { url?: unknown; spotifyAccessToken?: unknown } | undefined,
  ) {
    const listener = await this.accounts.requireListener(authorization);
    if (activePlaylistImports.has(listener)) throw new HttpException('A playlist import is already running.', 409);
    activePlaylistImports.add(listener);
    try {
      const playlist = await readPlaylistLink(text(body?.url, 2048), body?.spotifyAccessToken);
      const saved = await this.library.import(
        listener, playlist.name.slice(0, 160), playlist.tracks, playlist.sourceKey, true,
      );
      return { id: saved.id, name: saved.name, count: saved.trackIds.length,
        unavailable: playlist.tracks.filter((track) => track.unavailable).length };
    } finally {
      activePlaylistImports.delete(listener);
    }
  }

  @Post('library/import') async import(
    @Headers('authorization') authorization: string | undefined,
    @Body() body: { name?: unknown; tracks?: unknown; sourceKey?: unknown } | undefined,
  ) {
    const sourceKey = body?.sourceKey === undefined ? undefined : text(body.sourceKey);
    if (sourceKey === csvLikedSongsKey || (sourceKey && /^(youtube|spotify)-link:/.test(sourceKey))) {
      throw new BadRequestException('Use the playlist link importer for external playlists.');
    }
    if (!Array.isArray(body?.tracks) || (!sourceKey && body.tracks.length < 1) || body.tracks.length > 500) {
      throw new BadRequestException('Provide 1 to 500 tracks.');
    }
    return this.library.import(await this.accounts.requireListener(authorization), text(body.name), body.tracks, sourceKey);
  }

  @Get('lyrics/:id') async lyrics(
    @Param('id') id: string, @Headers('authorization') authorization?: string,
  ) {
    const provider = process.env.LICENSED_LYRICS_BASE_URL;
    if (!provider) throw new ServiceUnavailableException('A licensed lyrics provider has not been configured.');
    const listener = authorization ? await this.accounts.requireListener(authorization) : null;
    const track = await this.catalog.requireTrack(text(id), listener);
    const url = new URL('get', provider.replace(/\/?$/, '/'));
    if (url.protocol !== 'https:') throw new ServiceUnavailableException('Lyrics provider requires HTTPS.');
    url.searchParams.set('track_name', track.title);
    url.searchParams.set('artist_name', track.artist);
    if (track.durationSeconds) url.searchParams.set('duration', String(track.durationSeconds));
    const token = process.env.LICENSED_LYRICS_TOKEN;
    const response = await fetch(url, {
      signal: AbortSignal.timeout(5000),
      redirect: 'error',
      headers: token ? { Authorization: 'Bearer ' + token } : {},
    }).catch(() => null);
    if (response?.status === 404) throw new NotFoundException('Lyrics are unavailable.');
    if (!response?.ok) throw new ServiceUnavailableException('Lyrics provider is unavailable.');
    const data = await response.json() as Record<string, unknown>;
    return { syncedLyrics: typeof data.syncedLyrics === 'string' ? data.syncedLyrics : null };
  }

  @Get('metadata/recordings') async metadata(@Query('q') query?: string) {
    const contact = process.env.MUSICBRAINZ_CONTACT;
    if (!contact) throw new ServiceUnavailableException('MusicBrainz contact has not been configured.');
    const q = text(query, 120).replace(/["\\]/g, ' ');
    const now = Date.now();
    if (now < nextMetadataCall) throw new ServiceUnavailableException('Metadata is busy. Try again shortly.');
    nextMetadataCall = now + 1100;
    const url = new URL('https://musicbrainz.org/ws/2/recording');
    url.search = new URLSearchParams({ query: '"' + q + '"', fmt: 'json', limit: '10' }).toString();
    const response = await fetch(url, {
      headers: { 'User-Agent': 'Qube/0.1 (' + contact + ')' },
      signal: AbortSignal.timeout(5000),
    }).catch(() => null);
    if (!response?.ok) throw new ServiceUnavailableException('MusicBrainz is unavailable.');
    const data = await response.json() as Record<string, unknown>;
    return { recordings: Array.isArray(data.recordings) ? data.recordings : [] };
  }
}
