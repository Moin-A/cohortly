import asyncio
from contextlib import asynccontextmanager

import aio_pika
from fastapi import Depends, FastAPI, Request
from pydantic import BaseModel

from app import config
from app.auth import current_user_id
from app.embeddings import Embedder
from app.messaging.consumers import start_consumers
from app.messaging.events import declare_topology
from app.qdrant_store import CueStore


@asynccontextmanager
async def lifespan(fastapi_app: FastAPI):
    store = CueStore(url=config.QDRANT_URL, vector_size=config.VECTOR_SIZE)
    await store.ensure_collection()
    embedder = Embedder(api_key=config.GOOGLE_API_KEY)
    # Kept on the app so request handlers use these same instances
    # (see get_store / get_embedder below).
    fastapi_app.state.store = store
    fastapi_app.state.embedder = embedder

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


# Returned as the answer until the Gemini step is built. The sources are
# already real, and the response already has its final shape.
PLACEHOLDER_ANSWER = "Search isn't available yet. This is a placeholder answer."


TOP_K = 5  # how many matching cues a search returns


class SearchRequest(BaseModel):
    query: str


def get_store(request: Request) -> CueStore:
    return request.app.state.store


def get_embedder(request: Request) -> Embedder:
    return request.app.state.embedder


# Reached only through Rails (Api::TranscriptSearchesController), which checks
# that the user is in the recording's cohort; current_user_id is a second check.
@app.post("/media_files/{media_file_id}/search", dependencies=[Depends(current_user_id)])
async def search(
    media_file_id: int,
    body: SearchRequest,
    store: CueStore = Depends(get_store),
    embedder: Embedder = Depends(get_embedder),
) -> dict:
    vector = await embedder.embed(body.query)
    sources = await store.search(media_file_id, vector, limit=TOP_K)
    return {"answer": PLACEHOLDER_ANSWER, "sources": sources}
