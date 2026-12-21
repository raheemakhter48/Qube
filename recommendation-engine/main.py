"""FastAPI inference & training server behind Qube NestJS backend."""

from __future__ import annotations

import os
import time
from typing import Any

import numpy as np
from fastapi import FastAPI, Header, HTTPException
from pydantic import BaseModel, Field

from models.contextual_bandit import ContextualBandit
from models.sequential import SequentialPredictor
from models.two_tower import TwoTowerRetriever
from ranking.experiments import assign_variant, evaluate_guardrails
from training.train import (
    DATASET_VERSION,
    FEATURE_VERSION,
    MODEL_VERSION,
    load_registry,
    promote_if_better,
    rollback_model,
)

app = FastAPI(title="Qube Recommendation Engine", version="1.0.0")

EMBEDDING_DIM = 32
_retriever = TwoTowerRetriever(embedding_dim=EMBEDDING_DIM)
_sequential = SequentialPredictor(embedding_dim=EMBEDDING_DIM)
_bandit = ContextualBandit()


class ExplorationConfigRequest(BaseModel):
    enabled: bool
    exploration_ratio: float = Field(default=0.20, ge=0.0, le=0.5)


class RewardRequest(BaseModel):
    track_id: str
    reward: float


class GuardrailRequest(BaseModel):
    control: dict[str, float]
    treatment: dict[str, float]
    max_latency_ms: float = 250.0


class NextTrackRequest(BaseModel):
    user_embedding: list[float] = Field(default_factory=list)
    history_embeddings: list[list[float]] = Field(default_factory=list)
    candidate_ids: list[str] = Field(default_factory=list)
    candidate_embeddings: list[list[float]] = Field(default_factory=list)
    limit: int = Field(default=15, ge=1, le=50)


class TrainRequest(BaseModel):
    candidate_metrics: dict[str, float] = Field(default_factory=dict)
    baseline_metrics: dict[str, float] = Field(default_factory=dict)
    model_version: str = MODEL_VERSION


def _verify_internal_token(authorization: str | None) -> None:
    expected = os.getenv("INTERNAL_API_TOKEN")
    if not expected:
        raise HTTPException(status_code=503, detail="INTERNAL_API_TOKEN is not configured.")
    if authorization != f"Bearer {expected}":
        raise HTTPException(status_code=403, detail="Forbidden.")


def _pad(vec: list[float], dim: int = EMBEDDING_DIM) -> np.ndarray:
    arr = np.zeros(dim, dtype=np.float32)
    take = min(len(vec), dim)
    if take > 0:
        arr[:take] = np.asarray(vec[:take], dtype=np.float32)
    return arr


@app.get("/health")
def health() -> dict[str, Any]:
    registry = load_registry()
    return {
        "status": "ok",
        "model_version": registry.get("active_model_version") or MODEL_VERSION,
        "dataset_version": DATASET_VERSION,
        "feature_version": FEATURE_VERSION,
    }


@app.post("/v1/recommendations/next")
def next_tracks(req: NextTrackRequest) -> dict[str, Any]:
    started = time.perf_counter()
    if not req.candidate_ids or len(req.candidate_ids) != len(req.candidate_embeddings):
        return {
            "track_ids": [],
            "model_version": MODEL_VERSION,
            "dataset_version": DATASET_VERSION,
            "feature_version": FEATURE_VERSION,
            "latency_ms": round((time.perf_counter() - started) * 1000, 2),
            "fallback_used": True,
        }

    user_vec = _pad(req.user_embedding)
    cand_mat = np.stack([_pad(v) for v in req.candidate_embeddings])
    tt_scores = _retriever.score_candidates(user_vec, cand_mat)

    if req.history_embeddings:
        hist_mat = np.stack([_pad(v) for v in req.history_embeddings])
        seq_scores = _sequential.predict_scores(hist_mat, cand_mat)
        combined = 0.55 * tt_scores + 0.45 * seq_scores
    else:
        combined = tt_scores

    order = np.argsort(-combined)[: req.limit]
    registry = load_registry()
    return {
        "track_ids": [req.candidate_ids[int(i)] for i in order],
        "scores": [round(float(combined[int(i)]), 4) for i in order],
        "model_version": registry.get("active_model_version") or MODEL_VERSION,
        "dataset_version": DATASET_VERSION,
        "feature_version": FEATURE_VERSION,
        "latency_ms": round((time.perf_counter() - started) * 1000, 2),
        "fallback_used": False,
    }


@app.post("/v1/models/train")
def train_model(
    req: TrainRequest,
    authorization: str | None = Header(default=None),
) -> dict[str, Any]:
    _verify_internal_token(authorization)
    return promote_if_better(
        candidate_metrics=req.candidate_metrics,
        baseline_metrics=req.baseline_metrics,
        model_version=req.model_version,
    )


@app.post("/v1/models/rollback")
def rollback(authorization: str | None = Header(default=None)) -> dict[str, Any]:
    _verify_internal_token(authorization)
    return rollback_model()


@app.get("/v1/models/metrics")
def metrics(authorization: str | None = Header(default=None)) -> dict[str, Any]:
    _verify_internal_token(authorization)
    return {
        **load_registry(),
        "exploration_enabled": _bandit.enabled,
        "exploration_ratio": _bandit.exploration_ratio,
        "tracked_arms": len(_bandit.arms),
    }


@app.post("/v1/models/exploration")
def configure_exploration(
    req: ExplorationConfigRequest,
    authorization: str | None = Header(default=None),
) -> dict[str, Any]:
    """Enables/disables contextual bandit exploration immediately without stopping playback."""
    _verify_internal_token(authorization)
    _bandit.enabled = req.enabled
    _bandit.exploration_ratio = req.exploration_ratio
    return {
        "exploration_enabled": _bandit.enabled,
        "exploration_ratio": _bandit.exploration_ratio,
    }


@app.post("/v1/feedback/reward")
def feedback_reward(
    req: RewardRequest,
    authorization: str | None = Header(default=None),
) -> dict[str, Any]:
    _verify_internal_token(authorization)
    stats = _bandit.update(req.track_id, req.reward)
    return {
        "track_id": req.track_id,
        "pulls": stats.pulls,
        "mean_reward": round(stats.mean_reward, 4),
    }


@app.get("/v1/experiments/assign")
def experiment_assign(
    user_id: str,
    experiment_id: str = "phase04_bandit_v1",
    rollout_percent: int = 20,
) -> dict[str, Any]:
    return {
        "experiment_id": experiment_id,
        "variant": assign_variant(user_id, experiment_id, rollout_percent),
        "rollout_percent": rollout_percent,
    }


@app.post("/v1/experiments/guardrails")
def experiment_guardrails(
    req: GuardrailRequest,
    authorization: str | None = Header(default=None),
) -> dict[str, Any]:
    _verify_internal_token(authorization)
    return evaluate_guardrails(req.control, req.treatment, req.max_latency_ms)
