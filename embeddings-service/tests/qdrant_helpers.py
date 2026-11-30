# Shared by the Qdrant-backed tests. Tests use tiny vectors so they stay fast;
# the real service uses config.VECTOR_SIZE (3072).
VECTOR_SIZE = 8


def vector(seed: float) -> list[float]:
    return [seed] * VECTOR_SIZE


def axis(i: int) -> list[float]:
    """A vector pointing along one axis. Two different axes are completely
    unrelated (cosine 0), the same axis is a perfect match (cosine 1), so a
    test can say exactly which cue is closest to a query."""
    return [1.0 if position == i else 0.0 for position in range(VECTOR_SIZE)]
