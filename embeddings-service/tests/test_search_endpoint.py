import httpx
import pytest

from app.auth import current_user_id
from app.generation import GenerationError
from app.main import app, get_embedder, get_generator, get_store
from app.qdrant_store import CueStore
from app.vtt import Cue
from qdrant_helpers import axis

QUERY = "what did they say about the budget"


class FakeEmbedder:
    """Turns every query into axis(0), so the test decides which cue is closest."""

    def __init__(self):
        self.calls = []
        self.error = None

    async def embed(self, text: str) -> list[float]:
        self.calls.append(text)
        if self.error:
            raise self.error
        return axis(0)


class FakeGenerator:
    def __init__(self):
        self.error = None

    async def answer(self, _question: str, _passages: list[str]) -> str:
        if self.error:
            raise self.error
        return "They approved it."


@pytest.fixture
def embedder():
    return FakeEmbedder()


@pytest.fixture
def generator():
    return FakeGenerator()


@pytest.fixture
async def client(store: CueStore, embedder: FakeEmbedder, generator: FakeGenerator):
    # The route asks for get_store / get_embedder / get_generator; in tests they
    # hand back the in-memory store and the fakes instead of the real ones.
    app.dependency_overrides[get_store] = lambda: store
    app.dependency_overrides[get_embedder] = lambda: embedder
    app.dependency_overrides[get_generator] = lambda: generator
    app.dependency_overrides[current_user_id] = lambda: 1  # signed in; see test_auth.py
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as client:
        yield client
    app.dependency_overrides.clear()


async def test_search_returns_ok(client):
    response = await client.post("/media_files/3/search", json={"query": QUERY})

    assert response.status_code == 200


async def add_a_cue(store):
    await store.upsert_cues(3, 7, [Cue(sequence_index=0, text="the budget was approved", start=0.0, end=1.0)], [axis(0)])


async def test_search_returns_the_generated_answer(client, store):
    await add_a_cue(store)

    response = await client.post("/media_files/3/search", json={"query": QUERY})

    assert response.json()["answer"] == "They approved it."


def google_error() -> httpx.HTTPStatusError:
    request = httpx.Request("POST", "https://google.test/embed?key=secret-key")
    return httpx.HTTPStatusError(f"503 for {request.url}", request=request, response=httpx.Response(503, request=request))


@pytest.mark.parametrize("broken", ["embedder", "generator"])
@pytest.mark.parametrize("error", [google_error(), httpx.ReadTimeout("too slow"), GenerationError("no text")])
async def test_search_answers_502_when_google_fails_without_repeating_its_error(
    client, store, embedder, generator, caplog, broken, error
):
    await add_a_cue(store)
    {"embedder": embedder, "generator": generator}[broken].error = error

    response = await client.post("/media_files/3/search", json={"query": QUERY})

    assert response.status_code == 502
    assert "secret-key" not in response.text + caplog.text


async def test_search_returns_the_closest_cues_from_the_requested_video(client, store, embedder):
    await store.upsert_cues(3, 7, [Cue(sequence_index=12, text="the budget was approved", start=45.2, end=48.1)], [axis(0)])
    await store.upsert_cues(4, 9, [Cue(sequence_index=0, text="video 4 budget", start=0.0, end=1.0)], [axis(0)])

    response = await client.post("/media_files/3/search", json={"query": QUERY})

    assert embedder.calls == [QUERY]
    assert response.json()["sources"] == [
        {"media_file_id": 3, "transcode_id": 7, "chapter_id": None, "sequence_index": 12,
         "text": "the budget was approved", "start": 45.2, "end": 48.1, "score": pytest.approx(1.0)},
    ]


async def test_search_covers_the_assignments_rails_names(client, store):
    sections = [{"heading": "Rules", "text": "No late work"}]
    await store.save_sections(activity_id=12, chapter_id=4, title="Essay 1", sections=sections, vectors=[axis(0)])

    response = await client.post("/media_files/3/search", json={"query": QUERY, "activity_ids": [12]})

    assert [source["text"] for source in response.json()["sources"]] == ["No late work"]


async def test_search_returns_no_sources_for_a_video_with_no_cues(client):
    response = await client.post("/media_files/3/search", json={"query": QUERY})

    assert response.json()["sources"] == []


async def test_search_without_a_query_is_rejected_before_anything_is_embedded(client, embedder):
    response = await client.post("/media_files/3/search", json={})

    assert response.status_code == 422
    assert embedder.calls == []
