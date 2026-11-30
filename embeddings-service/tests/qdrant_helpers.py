# Shared by the Qdrant-backed tests. Tests use tiny vectors so they stay fast;
# the real service uses config.VECTOR_SIZE (3072).
VECTOR_SIZE = 8


def vector(seed: float) -> list[float]:
    return [seed] * VECTOR_SIZE
