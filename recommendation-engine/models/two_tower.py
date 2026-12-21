"""Two-Tower retrieval model (User Tower + Song Tower) with NumPy inference fallback."""

from __future__ import annotations

import numpy as np


def l2_normalize(vec: np.ndarray) -> np.ndarray:
    norm = np.linalg.norm(vec, axis=-1, keepdims=True)
    return np.where(norm > 1e-12, vec / norm, vec)


class TwoTowerRetriever:
    """Computes dot-product similarity s(u, i) = u^T * v_i for Top-K retrieval."""

    def __init__(self, embedding_dim: int = 32, seed: int = 42) -> None:
        self.embedding_dim = embedding_dim
        rng = np.random.default_rng(seed)
        self.user_proj = rng.normal(0.0, 0.1, size=(embedding_dim, embedding_dim))
        self.item_proj = rng.normal(0.0, 0.1, size=(embedding_dim, embedding_dim))

    def encode_user(self, user_features: np.ndarray) -> np.ndarray:
        return l2_normalize(user_features @ self.user_proj)

    def encode_item(self, item_features: np.ndarray) -> np.ndarray:
        return l2_normalize(item_features @ self.item_proj)

    def score_candidates(
        self,
        user_features: np.ndarray,
        candidate_features: np.ndarray,
    ) -> np.ndarray:
        u = self.encode_user(user_features)
        items = self.encode_item(candidate_features)
        return items @ u

    def top_k(
        self,
        user_features: np.ndarray,
        candidate_ids: list[str],
        candidate_features: np.ndarray,
        k: int = 15,
    ) -> list[tuple[str, float]]:
        if not candidate_ids or candidate_features.size == 0:
            return []
        scores = self.score_candidates(user_features, candidate_features)
        order = np.argsort(-scores)[:k]
        return [(candidate_ids[int(i)], float(scores[int(i)])) for i in order]
