import asyncio
from contextlib import asynccontextmanager

import aio_pika
from fastapi import FastAPI

from app import config
from app.embeddings import Embedder
from app.messaging.consumers import start_consumers
from app.messaging.events import declare_topology
from app.qdrant_store import CueStore


@asynccontextmanager
async def lifespan(_app: FastAPI):
    store = CueStore(url=config.QDRANT_URL, vector_size=config.VECTOR_SIZE)
    await store.ensure_collection()
    embedder = Embedder(api_key=config.GOOGLE_API_KEY)

    connection = await aio_pika.connect_robust(config.RABBITMQ_URL)
    channel = await connection.channel()
    await declare_topology(channel)

    consumers = start_consumers(channel, store, embedder)

    try:
        yield  # the server runs here
    finally:
        for task in consumers:
            task.cancel()
        # cancel() only requests it; wait for the loops to actually stop
        # before closing the connection they are using.
        await asyncio.gather(*consumers, return_exceptions=True)
        await connection.close()


app = FastAPI(title="embeddings-service", lifespan=lifespan)


@app.get("/health")
def health() -> dict:
    return {"status": "ok"}


# Returned until retrieval and the Gemini answer are built. The response
# already has its final shape, so a client can be built against it now.
PLACEHOLDER_ANSWER = "Search isn't available yet. This is a placeholder answer."


@app.post("/media_files/{media_file_id}/search")
def search(media_file_id: int) -> dict:
    return {"answer": PLACEHOLDER_ANSWER, "sources": []}
