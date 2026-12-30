import asyncio
import logging
from contextlib import asynccontextmanager

import aio_pika
import httpx
from fastapi import Depends, FastAPI, HTTPException, Request
from pydantic import BaseModel

from app import config
from app.auth import current_user_id
from app.embeddings import Embedder
from app.generation import GenerationError, Generator
from app.messaging.consumers import start_consumers
from app.messaging.events import declare_topology
from app.qdrant_store import CueStore
from app.search import answer_question

logger = logging.getLogger(__name__)


@asynccontextmanager
async def lifespan(fastapi_app: FastAPI):
    store = CueStore(url=config.QDRANT_URL, vector_size=config.VECTOR_SIZE)
    await store.ensure_collection()
    embedder = Embedder(api_key=config.GOOGLE_API_KEY)
    # Kept on the app so request handlers use these same instances
    # (see get_store / get_embedder / get_generator below).
    fastapi_app.state.store = store
    fastapi_app.state.embedder = embedder
    fastapi_app.state.generator = Generator(api_key=config.GOOGLE_API_KEY)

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


class SearchRequest(BaseModel):
    query: str
    # The assignments to look in too. Rails decides which ones.
    activity_ids: list[int] = []


def get_store(request: Request) -> CueStore:
    return request.app.state.store


def get_embedder(request: Request) -> Embedder:
    return request.app.state.embedder


def get_generator(request: Request) -> Generator:
    return request.app.state.generator


# Reached only through Rails (Api::TranscriptSearchesController), which checks
# that the user is in the recording's cohort; current_user_id is a second check.
@app.post("/media_files/{media_file_id}/search", dependencies=[Depends(current_user_id)])
async def search(
    media_file_id: int,
    body: SearchRequest,
    store: CueStore = Depends(get_store),
    embedder: Embedder = Depends(get_embedder),
    generator: Generator = Depends(get_generator),
) -> dict:
    try:
        return await answer_question(media_file_id, body.query, store, embedder, generator, body.activity_ids)
    except (httpx.HTTPError, GenerationError) as error:
        # Only the kind of failure: httpx's message has the URL, and the
        # embedding call's URL has the API key. `from None` keeps it out too.
        status = error.response.status_code if isinstance(error, httpx.HTTPStatusError) else ""
        logger.error("Search failed: %s %s", type(error).__name__, status)
        raise HTTPException(status_code=502, detail="Google didn't answer.") from None
