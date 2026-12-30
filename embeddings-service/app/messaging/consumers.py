import asyncio

import httpx

from app import config
from app.assignments import handle_assignment_published
from app.delete import handle_transcript_deleted
from app.embeddings import Embedder
from app.ingest import handle_transcript_ready
from app.messaging.events import consume
from app.qdrant_store import CueStore
from app.url_rewrite import resolve_fetch


async def _fetch(url: str) -> str:
    # Rails and ffmpeg both run on the host machine, so presigned URLs are
    # correctly signed for "localhost" — but this container is on Docker's
    # own network, where "localhost" means itself. CAPTIONS_URL_HOST lets
    # local dev point the connection at the docker-compose service instead;
    # unset (the production default), this is a no-op, since a real S3
    # presigned URL never contains "localhost".
    connect_url, headers = resolve_fetch(url, config.CAPTIONS_URL_HOST)
    async with httpx.AsyncClient(timeout=30) as client:
        response = await client.get(connect_url, headers=headers)
        response.raise_for_status()
        return response.text


def start_consumers(channel, store: CueStore, embedder: Embedder) -> list[asyncio.Task]:
    async def ready(body: dict) -> None:
        await handle_transcript_ready(body, store, embedder, _fetch)

    async def deleted(body: dict) -> None:
        await handle_transcript_deleted(body, store)

    async def published(body: dict) -> None:
        await handle_assignment_published(body, store, embedder)

    return [
        asyncio.create_task(consume(channel, "transcript_ready", ready)),
        asyncio.create_task(consume(channel, "transcript_deleted", deleted)),
        asyncio.create_task(consume(channel, "assignment_published", published)),
    ]
