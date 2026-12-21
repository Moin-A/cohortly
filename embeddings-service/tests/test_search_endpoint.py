import httpx
import pytest

from app import main
from app.auth import current_user_id
from app.main import app, get_embedder, get_store
from app.qdrant_store import CueStore
from app.vtt import Cue
from qdrant_helpers import axis

QUERY = "what did they say about the budget"


class FakeEmbedder:
    """Turns every query into axis(0), so the test decides which cue is closest."""

    def __init__(self):
        self.calls = []

    async def embed(self, text: str) -> list[float]:
        self.calls.append(text)
        return axis(0)


@pytest.fixture
def embedder():
    return FakeEmbedder()


@pytest.fixture
async def client(store: CueStore, embedder: FakeEmbedder):
    # The route asks for get_store / get_embedder; in tests they hand back the
    # in-memory store and the fake embedder instead of the real ones.
    app.dependency_overrides[get_store] = lambda: store
    app.dependency_overrides[get_embedder] = lambda: embedder
    app.dependency_overrides[current_user_id] = lambda: 1  # signed in; see test_auth.py
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as client:
        yield client
    app.dependency_overrides.clear()


async def test_search_returns_ok(client):
    response = await client.post("/media_files/3/search", json={"query": QUERY})

    assert response.status_code == 200


async def test_search_returns_a_placeholder_answer_until_the_llm_is_wired_in(client):
    response = await client.post("/media_files/3/search", json={"query": QUERY})

    assert response.json()["answer"] == main.PLACEHOLDER_ANSWER


async def test_search_returns_the_closest_cues_from_the_requested_video(client, store, embedder):
    await store.upsert_cues(3, 7, [Cue(sequence_index=12, text="the budget was approved", start=45.2, end=48.1)], [axis(0)])
    await store.upsert_cues(4, 9, [Cue(sequence_index=0, text="video 4 budget", start=0.0, end=1.0)], [axis(0)])

    response = await client.post("/media_files/3/search", json={"query": QUERY})

    assert embedder.calls == [QUERY]
    assert response.json()["sources"] == [
        {"media_file_id": 3, "transcode_id": 7, "sequence_index": 12,
         "text": "the budget was approved", "start": 45.2, "end": 48.1, "score": pytest.approx(1.0)},
    ]


async def test_search_returns_no_sources_for_a_video_with_no_cues(client):
    response = await client.post("/media_files/3/search", json={"query": QUERY})

    assert response.json()["sources"] == []


async def test_search_without_a_query_is_rejected_before_anything_is_embedded(client, embedder):
    response = await client.post("/media_files/3/search", json={})

    assert response.status_code == 422
    assert embedder.calls == []
