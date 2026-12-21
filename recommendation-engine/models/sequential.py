"""Sequential next-song predictor using exponential recency weighting (GRU interface)."""

from __future__ import annotations

import numpy as np


class SequentialPredictor:
    """Models recent listening sequence order [Song A -> B -> C -> next].

    Uses an exponentially weighted recurrent state transition compatible with
    a drop-in PyTorch GRU/Transformer replacement in later training runs.
    """

    def __init__(self, embedding_dim: int = 32, decay: float = 0.72) -> None:
        self.embedding_dim = embedding_dim
        self.decay = decay

    def encode_sequence(self, history_embeddings: np.ndarray) -> np.ndarray:
        if history_embeddings.size == 0:
            return np.zeros(self.embedding_dim, dtype=np.float32)
        state = np.zeros(self.embedding_dim, dtype=np.float32)
        for vec in history_embeddings:
            state = self.decay * state + (1.0 - self.decay) * vec
        norm = np.linalg.norm(state)
        return state / norm if norm > 1e-12 else state

    def predict_scores(
        self,
        history_embeddings: np.ndarray,
        candidate_embeddings: np.ndarray,
    ) -> np.ndarray:
        if candidate_embeddings.size == 0:
            return np.array([], dtype=np.float32)
        state = self.encode_sequence(history_embeddings)
        return candidate_embeddings @ state
