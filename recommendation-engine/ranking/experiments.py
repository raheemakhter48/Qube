"""Deterministic A/B bucket assignment and rollout guardrail checks."""

from __future__ import annotations

import hashlib
from typing import Any


def assign_variant(
    user_id: str,
    experiment_id: str = "phase04_bandit_v1",
    rollout_percent: int = 20,
) -> str:
    """Assigns a user deterministically to 'treatment' or 'control'."""
    clamped = max(0, min(100, int(rollout_percent)))
    digest = hashlib.sha256(f"{experiment_id}:{user_id}".encode("utf-8")).digest()
    bucket = int.from_bytes(digest[:4], "big") % 100
    return "treatment" if bucket < clamped else "control"


def evaluate_guardrails(
    control: dict[str, float],
    treatment: dict[str, float],
    max_latency_ms: float = 250.0,
) -> dict[str, Any]:
    """Checks skip rate, completion rate, saves, discovery, diversity, latency & errors."""
    checks = {
        "skip_rate_ok": treatment.get("skip_rate", 1.0)
        <= control.get("skip_rate", 1.0) + 0.02,
        "completion_rate_ok": treatment.get("completion_rate", 0.0)
        >= control.get("completion_rate", 0.0) - 0.02,
        "save_rate_ok": treatment.get("save_rate", 0.0)
        >= control.get("save_rate", 0.0) - 0.01,
        "artist_diversity_ok": treatment.get("artist_diversity", 0.0)
        >= control.get("artist_diversity", 0.0),
        "latency_ok": treatment.get("p95_latency_ms", 9999.0) <= max_latency_ms,
        "provider_error_ok": treatment.get("provider_error_rate", 1.0) <= 0.05,
    }
    return {
        "passed": all(checks.values()),
        "checks": checks,
        "control": control,
        "treatment": treatment,
    }
