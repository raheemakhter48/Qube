"""Versioned offline training and baseline-comparison pipeline for Qube."""

from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

DATASET_VERSION = "ds_v1"
FEATURE_VERSION = "feat_v1"
MODEL_VERSION = "two_tower_seq_v1"

REGISTRY_PATH = Path(__file__).resolve().parent.parent / "models" / "registry.json"


def load_registry() -> dict[str, Any]:
    if REGISTRY_PATH.exists():
        return json.loads(REGISTRY_PATH.read_text(encoding="utf-8"))
    return {
        "active_model_version": None,
        "previous_model_version": None,
        "dataset_version": DATASET_VERSION,
        "feature_version": FEATURE_VERSION,
        "metrics": {},
        "updated_at": None,
    }


def promote_if_better(
    candidate_metrics: dict[str, float],
    baseline_metrics: dict[str, float],
    model_version: str = MODEL_VERSION,
) -> dict[str, Any]:
    """Promotes a new model version only if Recall@20 and NDCG@10 do not regress."""
    registry = load_registry()
    improved = (
        candidate_metrics.get("recall_at_20", 0.0)
        >= baseline_metrics.get("recall_at_20", 0.0)
        and candidate_metrics.get("ndcg_at_10", 0.0)
        >= baseline_metrics.get("ndcg_at_10", 0.0)
    )
    if improved:
        registry["previous_model_version"] = registry.get("active_model_version")
        registry["active_model_version"] = model_version
    registry["dataset_version"] = DATASET_VERSION
    registry["feature_version"] = FEATURE_VERSION
    registry["metrics"] = candidate_metrics
    registry["baseline_metrics"] = baseline_metrics
    registry["promoted"] = improved
    registry["updated_at"] = datetime.now(timezone.utc).isoformat()

    REGISTRY_PATH.parent.mkdir(parents=True, exist_ok=True)
    REGISTRY_PATH.write_text(json.dumps(registry, indent=2), encoding="utf-8")
    return registry


def rollback_model() -> dict[str, Any]:
    """Rolls back active_model_version to previous_model_version."""
    registry = load_registry()
    prev = registry.get("previous_model_version")
    current = registry.get("active_model_version")
    registry["active_model_version"] = prev
    registry["previous_model_version"] = current
    registry["updated_at"] = datetime.now(timezone.utc).isoformat()
    REGISTRY_PATH.parent.mkdir(parents=True, exist_ok=True)
    REGISTRY_PATH.write_text(json.dumps(registry, indent=2), encoding="utf-8")
    return registry
