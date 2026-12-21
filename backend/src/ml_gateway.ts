import { Injectable } from '@nestjs/common';

export interface MlNextResponse {
  trackIds: string[];
  modelVersion: string;
  datasetVersion: string;
  featureVersion: string;
  latencyMs: number;
  fallbackUsed: boolean;
}

/**
 * Timeout-guarded client for the external FastAPI `recommendation-engine/`
 * service. Always falls back cleanly to the best working NestJS baseline when
 * unconfigured, slow, or rolled back.
 */
@Injectable()
export class MlGateway {
  private readonly baseUrl = (process.env.ML_RECOMMENDATION_URL ?? '').replace(/\/$/, '');
  private readonly timeoutMs = Math.max(200, Math.min(5000, Number(process.env.ML_TIMEOUT_MS ?? 1200)));

  get configured(): boolean {
    return this.baseUrl.length > 0;
  }

  async rankNext(payload: {
    userEmbedding: number[];
    historyEmbeddings: number[][];
    candidateIds: string[];
    candidateEmbeddings: number[][];
    limit: number;
  }): Promise<MlNextResponse | null> {
    if (!this.configured || payload.candidateIds.length === 0) return null;

    const started = Date.now();
    try {
      const response = await fetch(`${this.baseUrl}/v1/recommendations/next`, {
        method: 'POST',
        signal: AbortSignal.timeout(this.timeoutMs),
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          user_embedding: payload.userEmbedding,
          history_embeddings: payload.historyEmbeddings,
          candidate_ids: payload.candidateIds,
          candidate_embeddings: payload.candidateEmbeddings,
          limit: payload.limit,
        }),
      });
      if (!response.ok) return null;
      const data = await response.json() as Record<string, unknown>;
      const trackIds = Array.isArray(data.track_ids)
        ? data.track_ids.filter((id): id is string => typeof id === 'string')
        : [];
      return {
        trackIds,
        modelVersion: typeof data.model_version === 'string' ? data.model_version : 'unknown',
        datasetVersion: typeof data.dataset_version === 'string' ? data.dataset_version : 'unknown',
        featureVersion: typeof data.feature_version === 'string' ? data.feature_version : 'unknown',
        latencyMs: Date.now() - started,
        fallbackUsed: data.fallback_used === true || trackIds.length === 0,
      };
    } catch {
      // Zero-downtime fallback to Phase 02 / Phase 01 baseline.
      return null;
    }
  }
}
