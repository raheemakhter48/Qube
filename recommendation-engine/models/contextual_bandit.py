"""Contextual bandit exploration layer (default 80% exploit / 20% explore)."""

from __future__ import annotations

import os
import random
from dataclasses import dataclass, field
from typing import Any


@dataclass
class ArmStats:
    pulls: int = 0
    total_reward: float = 0.0

    @property
    def mean_reward(self) -> float:
        return self.total_reward / self.pulls if self.pulls > 0 else 0.0


@dataclass
class ContextualBandit:
    """Epsilon-greedy contextual bandit with instant kill-switch."""

    enabled: bool = field(
        default_factory=lambda: os.getenv("EXPLORATION_ENABLED", "true").lower() == "true"
    )
    exploration_ratio: float = field(
        default_factory=lambda: max(
            0.0, min(0.5, float(os.getenv("EXPLORATION_RATIO", "0.20")))
        )
    )
    arms: dict[str, ArmStats] = field(default_factory=dict)

    def update(self, track_id: str, reward: float) -> ArmStats:
        stats = self.arms.setdefault(track_id, ArmStats())
        stats.pulls += 1
        stats.total_reward += reward
        return stats

    def blend(
        self,
        exploit_ids: list[str],
        explore_ids: list[str],
        limit: int = 15,
        seed: int | None = None,
    ) -> tuple[list[str], list[str]]:
        """Blends exploitation and exploration lists at the configured ratio.

        Returns `(selected_ids, exploration_slots)`.
        """
        if not self.enabled or self.exploration_ratio <= 0.0 or not explore_ids:
            return exploit_ids[:limit], []

        rng = random.Random(seed)
        selected: list[str] = []
        used: set[str] = set()
        explored: list[str] = []

        exploit_iter = iter(exploit_ids)
        explore_iter = iter(
            sorted(
                explore_ids,
                key=lambda tid: self.arms.get(tid, ArmStats()).mean_reward,
                reverse=True,
            )
        )

        while len(selected) < limit:
            should_explore = rng.random() < self.exploration_ratio
            candidate = None
            source_is_explore = False

            if should_explore:
                candidate = self._next_unused(explore_iter, used)
                source_is_explore = candidate is not None
            if candidate is None:
                candidate = self._next_unused(exploit_iter, used)
                source_is_explore = False
            if candidate is None:
                candidate = self._next_unused(explore_iter, used)
                source_is_explore = candidate is not None
            if candidate is None:
                break

            used.add(candidate)
            selected.append(candidate)
            if source_is_explore:
                explored.append(candidate)

        return selected, explored

    @staticmethod
    def _next_unused(iterator: Any, used: set[str]) -> str | None:
        for item in iterator:
            if item not in used:
                return item
        return None
