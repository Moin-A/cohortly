import asyncio
from typing import Awaitable, Callable

from app.embeddings import Embedder
from app.qdrant_store import CueStore
from app.vtt import parse_vtt

EMBED_CONCURRENCY = 8


async def handle_transcript_ready(
    body: dict, store: CueStore, embedder: Embedder, http_get: Callable[[str], Awaitable[str]]
) -> None:
    media_file_id, transcode_id = body["media_file_id"], body["transcode_id"]

    vtt_text = await http_get(body["captions_url"])  # raises on failure — the caller's retry topology handles it
    cues = parse_vtt(vtt_text)

    already = await store.existing_indices(media_file_id)
    missing = [cue for cue in cues if cue.sequence_index not in already]

    semaphore = asyncio.Semaphore(EMBED_CONCURRENCY)

    async def embed_one(cue):
        async with semaphore:
            return await embedder.embed(cue.text)

    vectors = await asyncio.gather(*(embed_one(cue) for cue in missing))
    await store.upsert_cues(media_file_id, transcode_id, missing, vectors)

    # A re-transcription can produce fewer cues than before; anything beyond
    # the new count is stale and would otherwise linger in search forever.
    await store.trim_to(media_file_id, cue_count=len(cues))
