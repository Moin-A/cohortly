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
