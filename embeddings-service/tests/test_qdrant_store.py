import pytest
from qdrant_client import AsyncQdrantClient

from app.qdrant_store import CueStore
from app.vtt import Cue

VECTOR_SIZE = 8


def vector(seed: float) -> list[float]:
    return [seed] * VECTOR_SIZE


@pytest.fixture
async def store():
    store = CueStore(vector_size=VECTOR_SIZE, client=AsyncQdrantClient(location=":memory:"))
    await store.ensure_collection()
    yield store


@pytest.mark.asyncio
async def test_upsert_then_read_back_and_delete(store: CueStore):
    media_file_id, transcode_id = 9001, 1
    cues = [Cue(sequence_index=0, text="a", start=0.0, end=1.0), Cue(sequence_index=1, text="b", start=1.0, end=2.0)]

    await store.upsert_cues(media_file_id, transcode_id, cues, [vector(0.1), vector(0.2)])

    assert await store.existing_indices(media_file_id) == {0, 1}

    await store.delete_media_file(media_file_id)

    assert await store.existing_indices(media_file_id) == set()


@pytest.mark.asyncio
async def test_upserting_the_same_cue_twice_does_not_duplicate(store: CueStore):
    media_file_id = 9002
    cue = [Cue(sequence_index=0, text="a", start=0.0, end=1.0)]

    await store.upsert_cues(media_file_id, 1, cue, [vector(0.1)])
    await store.upsert_cues(media_file_id, 1, cue, [vector(0.1)])  # redelivered

    assert await store.existing_indices(media_file_id) == {0}
    await store.delete_media_file(media_file_id)


@pytest.mark.asyncio
async def test_a_single_cue_video_has_no_neighbors(store: CueStore):
    media_file_id = 9003
    await store.upsert_cues(media_file_id, 1, [Cue(sequence_index=0, text="only", start=0.0, end=1.0)], [vector(0.1)])

    assert await store.existing_indices(media_file_id) == {0}  # no -1 or 1 present, and nothing errors
    await store.delete_media_file(media_file_id)


@pytest.mark.asyncio
async def test_trim_to_removes_orphaned_higher_indexed_cues(store: CueStore):
    media_file_id = 9004
    cues = [Cue(sequence_index=i, text=str(i), start=float(i), end=float(i + 1)) for i in range(5)]
    await store.upsert_cues(media_file_id, 1, cues, [vector(i) for i in range(5)])

    await store.trim_to(media_file_id, cue_count=3)

    assert await store.existing_indices(media_file_id) == {0, 1, 2}
    await store.delete_media_file(media_file_id)


@pytest.mark.asyncio
async def test_deleting_a_media_file_that_was_never_ingested_is_a_no_op(store: CueStore):
    await store.delete_media_file(999_999)  # must not raise
