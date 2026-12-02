import asyncio

import pytest

from app.embeddings import Embedder


@pytest.mark.asyncio
async def test_embed_returns_the_vector_from_the_response():
    async def fake_client(text: str, api_key: str) -> list[float]:
        assert text == "hello"
        assert api_key == "test-key"
        return [0.1, 0.2, 0.3]

    embedder = Embedder(api_key="test-key", client=fake_client)

    assert await embedder.embed("hello") == [0.1, 0.2, 0.3]


@pytest.mark.asyncio
async def test_one_embedder_never_has_more_than_its_limit_in_flight_across_all_callers():
    in_flight = 0
    peak = 0

    async def slow_client(_text: str, _api_key: str) -> list[float]:
        nonlocal in_flight, peak
        in_flight += 1
        peak = max(peak, in_flight)
        await asyncio.sleep(0.01)  # stands in for waiting on Google
        in_flight -= 1
        return [0.0]

    embedder = Embedder(api_key="test-key", client=slow_client)

    # Two callers (like two messages handled at once) share the same embedder.
    async def caller():
        await asyncio.gather(*(embedder.embed("x") for _ in range(Embedder.CONCURRENCY)))

    await asyncio.gather(caller(), caller())

    assert peak == Embedder.CONCURRENCY
