import asyncio

import pytest

from app.ingest import handle_transcript_ready
from app.qdrant_store import CueStore
from qdrant_helpers import VECTOR_SIZE

VTT = "\n\n".join(
    ["WEBVTT"] + [f"00:00:{i:02d}.000 --> 00:00:{i + 1:02d}.000\ncue {i}" for i in range(20)]
) + "\n"


class FakeEmbedder:
    async def embed(self, text: str) -> list[float]:
        return [float(len(text))] * VECTOR_SIZE


async def fetch_vtt(_url: str) -> str:
    return VTT


@pytest.mark.asyncio
async def test_delivering_the_same_message_concurrently_twice_never_duplicates(store: CueStore):
    media_file_id = 6001
    body = {"media_file_id": media_file_id, "transcode_id": 1, "language": "en-US", "captions_url": "https://example/x.vtt"}

    await asyncio.gather(
        handle_transcript_ready(body, store, FakeEmbedder(), fetch_vtt),
        handle_transcript_ready(body, store, FakeEmbedder(), fetch_vtt),
    )

    assert await store.existing_indices(media_file_id) == set(range(20))
    await store.delete_media_file(media_file_id)
