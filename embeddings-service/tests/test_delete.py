import pytest

from app.delete import handle_transcript_deleted
from app.qdrant_store import CueStore
from app.vtt import Cue
from qdrant_helpers import VECTOR_SIZE


@pytest.mark.asyncio
async def test_deletes_every_cue_for_the_media_file(store: CueStore):
    media_file_id = 7001
    await store.upsert_cues(media_file_id, 1, [Cue(sequence_index=0, text="a", start=0.0, end=1.0)], [[0.1] * VECTOR_SIZE])

    await handle_transcript_deleted({"media_file_id": media_file_id}, store)

    assert await store.existing_indices(media_file_id) == set()


@pytest.mark.asyncio
async def test_deleting_a_media_file_with_nothing_ingested_does_not_raise(store: CueStore):
    await handle_transcript_deleted({"media_file_id": 999_998}, store)
