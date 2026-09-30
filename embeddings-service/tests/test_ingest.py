import pytest
from qdrant_client import AsyncQdrantClient

from app.ingest import handle_transcript_ready
from app.qdrant_store import CueStore

VECTOR_SIZE = 8
VTT = "WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nHi.\n\n00:00:01.000 --> 00:00:02.000\nThere.\n"


def vector(seed: float) -> list[float]:
    return [seed] * VECTOR_SIZE


class FakeEmbedder:
    def __init__(self):
        self.calls = []

    async def embed(self, text: str) -> list[float]:
        self.calls.append(text)
        return vector(len(self.calls))


@pytest.fixture
async def store():
    store = CueStore(vector_size=VECTOR_SIZE, client=AsyncQdrantClient(location=":memory:"))
    await store.ensure_collection()
    yield store


async def fetch_vtt(_url: str) -> str:
    return VTT


@pytest.mark.asyncio
async def test_embeds_and_stores_every_cue(store: CueStore):
    body = {"media_file_id": 8001, "transcode_id": 1, "language": "en-US", "captions_url": "https://example/captions.vtt"}
    embedder = FakeEmbedder()

    await handle_transcript_ready(body, store, embedder, fetch_vtt)

    assert await store.existing_indices(8001) == {0, 1}
    assert embedder.calls == ["Hi.", "There."]
    await store.delete_media_file(8001)


@pytest.mark.asyncio
async def test_a_retry_only_re_embeds_cues_that_are_still_missing(store: CueStore):
    body = {"media_file_id": 8002, "transcode_id": 1, "language": "en-US", "captions_url": "https://example/captions.vtt"}
    # Simulate a first attempt that only got as far as cue 0.
    await store.upsert_cues(8002, 1, [__import__("app.vtt", fromlist=["Cue"]).Cue(sequence_index=0, text="Hi.", start=0.0, end=1.0)], [vector(9)])
    embedder = FakeEmbedder()

    await handle_transcript_ready(body, store, embedder, fetch_vtt)

    assert embedder.calls == ["There."]  # cue 0 was already there, only cue 1 was embedded
    assert await store.existing_indices(8002) == {0, 1}
    await store.delete_media_file(8002)


@pytest.mark.asyncio
async def test_a_shorter_re_transcription_trims_orphaned_cues(store: CueStore):
    from app.vtt import Cue

    media_file_id = 8003
    await store.upsert_cues(media_file_id, 1, [Cue(sequence_index=i, text=str(i), start=0.0, end=1.0) for i in range(5)], [vector(i) for i in range(5)])
    body = {"media_file_id": media_file_id, "transcode_id": 2, "language": "en-US", "captions_url": "https://example/captions.vtt"}

    await handle_transcript_ready(body, store, FakeEmbedder(), fetch_vtt)  # VTT here has only 2 cues

    assert await store.existing_indices(media_file_id) == {0, 1}
    await store.delete_media_file(media_file_id)


@pytest.mark.asyncio
async def test_an_unreachable_captions_url_raises_instead_of_silently_producing_nothing(store: CueStore):
    async def broken_fetch(_url: str) -> str:
        raise ConnectionError("connection refused")

    body = {"media_file_id": 8004, "transcode_id": 1, "language": "en-US", "captions_url": "https://example/captions.vtt"}

    with pytest.raises(ConnectionError):
        await handle_transcript_ready(body, store, FakeEmbedder(), broken_fetch)
