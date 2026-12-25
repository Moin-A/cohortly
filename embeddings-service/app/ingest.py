import asyncio
from typing import Awaitable, Callable

from app.embeddings import Embedder
from app.qdrant_store import CueStore
from app.vtt import Cue, parse_vtt

HttpGet = Callable[[str], Awaitable[str]]


async def handle_transcript_ready(body: dict, store: CueStore, embedder: Embedder, http_get: HttpGet) -> None:
    media_file_id, transcode_id = body["media_file_id"], body["transcode_id"]

    cues = await fetch_cues(body["captions_url"], http_get)
    missing = await missing_cues(cues, media_file_id, store)
    vectors = await embed_all(missing, embedder)

    await store.upsert_cues(media_file_id, transcode_id, missing, vectors, chapter_id=body.get("chapter_id"))

    # A re-transcription can produce fewer cues than before; anything beyond
    # the new count is stale and would otherwise linger in search forever.
    await store.trim_to(media_file_id, cue_count=len(cues))


async def fetch_cues(captions_url: str, http_get: HttpGet) -> list[Cue]:
    vtt_text = await http_get(captions_url)  # raises on failure — the caller's retry topology handles it
    return parse_vtt(vtt_text)


async def missing_cues(cues: list[Cue], media_file_id: int, store: CueStore) -> list[Cue]:
    # A redelivered message skips the cues an earlier attempt already stored.
    already = await store.existing_indices(media_file_id)
    return [cue for cue in cues if cue.sequence_index not in already]


async def embed_all(cues: list[Cue], embedder: Embedder) -> list[list[float]]:
    # Starts every cue at once; the embedder itself limits how many reach
    # Google at the same time. Vectors come back in the same order as cues.
    return await asyncio.gather(*(embedder.embed(cue.text) for cue in cues))
