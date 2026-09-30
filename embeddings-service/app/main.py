import asyncio
from contextlib import asynccontextmanager

import aio_pika
import httpx
from fastapi import FastAPI

from app import config
from app.delete import handle_transcript_deleted
from app.embeddings import Embedder
from app.events import consume, declare_topology
from app.ingest import handle_transcript_ready
from app.qdrant_store import CueStore

_tasks: list[asyncio.Task] = []


async def _fetch(url: str) -> str:
    async with httpx.AsyncClient(timeout=30) as client:
        response = await client.get(url)
        response.raise_for_status()
        return response.text


@asynccontextmanager
async def lifespan(_app: FastAPI):
    store = CueStore(url=config.QDRANT_URL, vector_size=config.VECTOR_SIZE)
    await store.ensure_collection()
    embedder = Embedder(api_key=config.GOOGLE_API_KEY)

    connection = await aio_pika.connect_robust(config.RABBITMQ_URL)
    channel = await connection.channel()
    await declare_topology(channel)

    async def ready(body: dict) -> None:
        await handle_transcript_ready(body, store, embedder, _fetch)

    async def deleted(body: dict) -> None:
        await handle_transcript_deleted(body, store)

    _tasks.append(asyncio.create_task(consume(channel, "transcript_ready", ready)))
    _tasks.append(asyncio.create_task(consume(channel, "transcript_deleted", deleted)))

    yield

    for task in _tasks:
        task.cancel()
    await connection.close()


app = FastAPI(title="embeddings-service", lifespan=lifespan)


@app.get("/health")
def health() -> dict:
    return {"status": "ok"}
