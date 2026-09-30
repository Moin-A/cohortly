# Embeddings Service Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A new Python/FastAPI service that consumes `transcript.ready` and `transcript.deleted` events from RabbitMQ, embeds transcript cues with Google's embedding API, and keeps a Qdrant collection in sync — so every video's transcript becomes searchable, and disappears when the video is replaced.

**Architecture:** One consumer process per event type, both started from the same FastAPI app's lifespan. Ingestion fetches the finished `.vtt`, embeds only the cues not already in Qdrant (idempotent, deterministic point IDs), and upserts. Deletion is one filter-based delete by `media_file_id`. Both queues share one retry topology: a failed message is nacked into a 30-second delay queue that dead-letters back to the main queue, up to 5 cycles, then falls into a permanent dead-letter queue for manual inspection. On the Rails side, one small addition publishes `transcript.deleted` from the point a video is superseded.

**Tech Stack:** Python 3.12, FastAPI, `aio-pika` (async RabbitMQ client), `qdrant-client` (async), `httpx`, `pytest` + `pytest-asyncio`. Ruby/Rails 8.1 for the one small addition. Docker Compose for local Qdrant and the service itself.

**Spec:** `docs/superpowers/specs/2026-09-30-embeddings-service-design.md`

## Global Constraints

- Qdrant collection name: `transcript_cues`.
- Point ID: `uuid5(NAMESPACE_URL, f"{media_file_id}:{sequence_index}")` — deterministic, so writing the same cue twice never duplicates.
- Embedding model: Google's `text-embedding-004`, output vector size confirmed against the real API response in Task 3 (not assumed) before the Qdrant collection is created in Task 4.
- `EMBED_CONCURRENCY = 8` — bounds concurrent embedding calls per video (matches the Rails-side `Video::Transcriber::CONCURRENCY`).
- Exchange: `cohortly.events` (topic, durable) — already declared by the Rails side; this service only ever re-declares it idempotently, never assumes it owns it.
- Queues: `transcript_ready` (routing key `transcript.ready`), `transcript_deleted` (routing key `transcript.deleted`).
- Retry topology: on nack, a message goes to a per-queue `.retry` queue (`x-message-ttl: 30000`), which dead-letters back to the real queue by name after 30s. After 5 such cycles (read from the message's `x-death` header), it is rejected without requeue into a permanent `.dead` queue instead of cycling again.
- No search/query endpoint in this phase — out of scope, per the spec.
- No grouped/windowed chunking — one embedding per subtitle cue, per the spec.
- Tests hit real Qdrant and real RabbitMQ (`docker compose up -d`); only the Google embedding call is faked, via dependency injection, never network-mocked.
- Ruby side: end every commit message with the trailers already used throughout this repo's phase-5 work.

## Review Focus

1. **A cue containing WebVTT markup** (`<i>italic</i>`, HTML entities like `&amp;`) — the parser must strip it to plain text before embedding, not embed the tags literally. Pinned in Task 2.
2. **A video with exactly one cue** — neighbor lookups (`sequence_index - 1` / `+ 1`) must return nothing gracefully, not error. Pinned in Task 4.
3. **A video re-ingested with fewer cues than its previous transcript** (re-transcription produced a shorter segmentation) — without care, old cues at now-unused higher `sequence_index` values are silently orphaned in Qdrant forever, polluting search results for a video whose real transcript no longer has that content. Pinned in Task 6: after upserting, delete any existing points for that `media_file_id` whose `sequence_index` is beyond the new cue count.
4. **`transcript.deleted` for a `media_file_id` that was never ingested** (e.g. a video that failed before captions ever existed) — must be a harmless no-op, not an error. Pinned in Task 7.
5. **An unreachable or expired `captions_url`** — must raise a clear, retryable error that enters the retry topology, not crash unhandled or silently produce zero cues. Pinned in Task 6.

---

## File Structure

| File | Responsibility |
|---|---|
| `embeddings-service/Dockerfile` | Container image |
| `embeddings-service/requirements.txt` | Python dependencies |
| `embeddings-service/pytest.ini` | pytest + asyncio config |
| `embeddings-service/app/config.py` | Settings from environment variables |
| `embeddings-service/app/vtt.py` | Parses WebVTT text into ordered `Cue` objects |
| `embeddings-service/app/embeddings.py` | Calls Google's embedding API for one cue's text |
| `embeddings-service/app/qdrant_store.py` | Collection setup, existing-index lookup, upsert, filter-delete |
| `embeddings-service/app/events.py` | RabbitMQ topology (exchange, queues, retry/dead-letter) and a generic consume loop |
| `embeddings-service/app/ingest.py` | The `transcript.ready` handler |
| `embeddings-service/app/delete.py` | The `transcript.deleted` handler |
| `embeddings-service/app/main.py` | FastAPI app, `/health`, starts both consumers on startup |
| `embeddings-service/tests/*` | One test file per module above, plus an idempotency stress test |
| `docker-compose.yml` | Gains `qdrant` and `embeddings-service` |
| `app/models/media_file.rb` | Gains the `transcript.deleted` publish |

---

### Task 1: Python project skeleton, Docker, and a working health check

**Files:**
- Create: `embeddings-service/Dockerfile`, `embeddings-service/requirements.txt`, `embeddings-service/pytest.ini`, `embeddings-service/app/__init__.py`, `embeddings-service/app/main.py`
- Modify: `docker-compose.yml`
- Test: `embeddings-service/tests/test_health.py`

**Interfaces:**
- Produces: a running FastAPI app reachable at `http://localhost:8100/health`, returning `{"status": "ok"}`.

- [ ] **Step 1: Write the failing test**

`embeddings-service/tests/test_health.py`:

```python
from fastapi.testclient import TestClient

from app.main import app


def test_health_returns_ok():
    client = TestClient(app)

    response = client.get("/health")

    assert response.status_code == 200
    assert response.json() == {"status": "ok"}
```

- [ ] **Step 2: Run it to verify it fails**

```bash
cd embeddings-service && pip install -r requirements.txt  # requirements.txt doesn't exist yet
```

Expected: FAIL — `requirements.txt` not found (nothing to import `app` from yet either).

- [ ] **Step 3: Write the dependencies, config, and app**

`embeddings-service/requirements.txt`:

```
fastapi>=0.115
uvicorn[standard]>=0.32
aio-pika>=9.4
qdrant-client>=1.11
httpx>=0.27
pytest>=8.3
pytest-asyncio>=0.24
```

`embeddings-service/pytest.ini`:

```ini
[pytest]
asyncio_mode = auto
```

`embeddings-service/app/__init__.py`: (empty file)

`embeddings-service/app/main.py`:

```python
from fastapi import FastAPI

app = FastAPI(title="embeddings-service")


@app.get("/health")
def health() -> dict:
    return {"status": "ok"}
```

`embeddings-service/Dockerfile`:

```dockerfile
FROM python:3.12-slim

WORKDIR /srv

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app ./app

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
```

- [ ] **Step 4: Wire it into docker-compose.yml**

Add to `docker-compose.yml`, inside `services:`:

```yaml
  qdrant:
    image: qdrant/qdrant:v1.11.5
    ports:
      - "6333:6333" # REST API
      - "6334:6334" # gRPC

  embeddings-service:
    build: ./embeddings-service
    ports:
      - "8100:8000"
    environment:
      RABBITMQ_URL: amqp://guest:guest@rabbitmq:5672
      QDRANT_URL: http://qdrant:6333
      GOOGLE_API_KEY: ${GOOGLE_API_KEY}
    depends_on:
      - rabbitmq
      - qdrant
```

- [ ] **Step 5: Run to verify it passes**

```bash
cd embeddings-service && pip install -r requirements.txt && python -m pytest tests/test_health.py -v
```

Expected: `1 passed`

- [ ] **Step 6: Bring it up for real**

```bash
cd /Users/apple/Downloads/cohortly && docker compose up -d --build embeddings-service qdrant
curl -s http://localhost:8100/health
```

Expected: `{"status":"ok"}`

- [ ] **Step 7: Commit**

```bash
git add embeddings-service docker-compose.yml
git commit -m "Add embeddings-service skeleton with a health check"
```

---

### Task 2: WebVTT parser

**Files:**
- Create: `embeddings-service/app/vtt.py`
- Test: `embeddings-service/tests/test_vtt.py`

**Interfaces:**
- Produces: `Cue` (a `dataclass` with `sequence_index: int`, `text: str`, `start: float`, `end: float`) and `parse_vtt(text: str) -> list[Cue]`.

- [ ] **Step 1: Write the failing test**

`embeddings-service/tests/test_vtt.py`:

```python
from app.vtt import Cue, parse_vtt

SAMPLE = """WEBVTT
X-TIMESTAMP-MAP=MPEGTS:133500,LOCAL:00:00:00.000

00:00:01.000 --> 00:00:02.000
Hello there.

00:00:02.500 --> 00:00:04.000
This is <i>cue two</i> &amp; more.
"""


def test_parses_cues_in_order_with_sequence_index():
    cues = parse_vtt(SAMPLE)

    assert cues == [
        Cue(sequence_index=0, text="Hello there.", start=1.0, end=2.0),
        Cue(sequence_index=1, text="This is cue two & more.", start=2.5, end=4.0),
    ]


def test_a_single_cue_video_parses_to_one_cue():
    single = "WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nOnly this.\n"

    cues = parse_vtt(single)

    assert cues == [Cue(sequence_index=0, text="Only this.", start=0.0, end=1.0)]
```

- [ ] **Step 2: Run to verify it fails**

```bash
cd embeddings-service && python -m pytest tests/test_vtt.py -v
```

Expected: FAIL — `ModuleNotFoundError: No module named 'app.vtt'`

- [ ] **Step 3: Implement**

`embeddings-service/app/vtt.py`:

```python
import re
from dataclasses import dataclass

# WEBVTT allows inline markup tags (<i>, <b>, <c>, timestamps) and HTML
# entities inside cue text; both are stripped before embedding, since the
# tags carry no semantic meaning and would otherwise pollute the vector.
_TAG_RE = re.compile(r"<[^>]+>")
_TIMESTAMP_LINE_RE = re.compile(r"^(\d{2}:\d{2}:\d{2}\.\d{3}) --> (\d{2}:\d{2}:\d{2}\.\d{3})")
_ENTITIES = {"&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": '"', "&apos;": "'"}


@dataclass
class Cue:
    sequence_index: int
    text: str
    start: float
    end: float


def parse_vtt(text: str) -> list[Cue]:
    blocks = re.split(r"\n{2,}", text.strip())
    cues: list[Cue] = []

    for block in blocks:
        lines = block.splitlines()
        timestamp_line = next((line for line in lines if _TIMESTAMP_LINE_RE.match(line)), None)
        if timestamp_line is None:
            continue  # the WEBVTT header, X-TIMESTAMP-MAP line, etc.

        match = _TIMESTAMP_LINE_RE.match(timestamp_line)
        start, end = _parse_timestamp(match.group(1)), _parse_timestamp(match.group(2))
        body = " ".join(lines[lines.index(timestamp_line) + 1:])
        cues.append(Cue(sequence_index=len(cues), text=_clean(body), start=start, end=end))

    return cues


def _clean(text: str) -> str:
    text = _TAG_RE.sub("", text)
    for entity, replacement in _ENTITIES.items():
        text = text.replace(entity, replacement)
    return text.strip()


def _parse_timestamp(value: str) -> float:
    hours, minutes, rest = value.split(":")
    seconds, millis = rest.split(".")
    return int(hours) * 3600 + int(minutes) * 60 + int(seconds) + int(millis) / 1000
```

- [ ] **Step 4: Run to verify it passes**

```bash
cd embeddings-service && python -m pytest tests/test_vtt.py -v
```

Expected: `2 passed`

- [ ] **Step 5: Commit**

```bash
git add embeddings-service/app/vtt.py embeddings-service/tests/test_vtt.py
git commit -m "Add WebVTT parser for the embeddings service"
```

---

### Task 3: Google embeddings client

**Files:**
- Create: `embeddings-service/app/embeddings.py`
- Test: `embeddings-service/tests/test_embeddings.py`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `Embedder` class — `Embedder(api_key: str, client: Callable | None = None)`, `async def embed(self, text: str) -> list[float]`. `client`, if given, replaces the real HTTP call — tests inject a fake, exactly mirroring how `Video::Transcriber` takes a `client:` parameter on the Ruby side. `Embedder.MODEL = "text-embedding-004"`.

- [ ] **Step 1: Write the failing test**

`embeddings-service/tests/test_embeddings.py`:

```python
import pytest

from app.embeddings import Embedder


@pytest.mark.asyncio
async def test_embed_returns_the_vector_from_the_response():
    async def fake_client(text: str, api_key: str) -> list[float]:
        assert text == "hello"
        assert api_key == "test-key"
        return [0.1, 0.2, 0.3]

    embedder = Embedder(api_key="test-key", client=fake_client)

    assert await embedder.embed("hello") == [0.1, 0.2, 0.3]
```

- [ ] **Step 2: Run to verify it fails**

```bash
cd embeddings-service && python -m pytest tests/test_embeddings.py -v
```

Expected: FAIL — `ModuleNotFoundError: No module named 'app.embeddings'`

- [ ] **Step 3: Implement**

`embeddings-service/app/embeddings.py`:

```python
from typing import Awaitable, Callable

import httpx

Client = Callable[[str, str], Awaitable[list[float]]]


class Embedder:
    MODEL = "text-embedding-004"
    ENDPOINT = f"https://generativelanguage.googleapis.com/v1beta/models/{MODEL}:embedContent"

    def __init__(self, api_key: str, client: Client | None = None):
        self.api_key = api_key
        self.client = client or self._real_call

    async def embed(self, text: str) -> list[float]:
        return await self.client(text, self.api_key)

    async def _real_call(self, text: str, api_key: str) -> list[float]:
        async with httpx.AsyncClient(timeout=30) as http:
            response = await http.post(
                self.ENDPOINT,
                params={"key": api_key},
                json={"content": {"parts": [{"text": text}]}},
            )
            response.raise_for_status()
            return response.json()["embedding"]["values"]
```

- [ ] **Step 4: Run to verify it passes**

```bash
cd embeddings-service && python -m pytest tests/test_embeddings.py -v
```

Expected: `1 passed`

- [ ] **Step 5: Verify the real call against Google's actual API, and confirm the vector size**

This is the one place this plan's code is a best-effort starting point, not a guarantee — Google's exact endpoint shape should be confirmed once, here, against a real key, before anything downstream (Task 4's collection) depends on the vector size.

```bash
cd embeddings-service && python -c "
import asyncio, os
from app.embeddings import Embedder

async def main():
    embedder = Embedder(api_key=os.environ['GOOGLE_API_KEY'])
    vector = await embedder.embed('hello world')
    print(len(vector), vector[:3])

asyncio.run(main())
"
```

Expected: prints a vector length (e.g. `768`) and its first few values. **Record this length** — Task 4 needs it exactly. If the response shape differs from what Step 3 assumes (field names, nesting), adjust `_real_call` to match what actually comes back, and re-run this step until it prints a real vector.

- [ ] **Step 6: Commit**

```bash
git add embeddings-service/app/embeddings.py embeddings-service/tests/test_embeddings.py
git commit -m "Add Google embeddings client for the embeddings service"
```

---

### Task 4: Qdrant store

**Files:**
- Create: `embeddings-service/app/qdrant_store.py`
- Test: `embeddings-service/tests/test_qdrant_store.py`

**Interfaces:**
- Consumes: `Cue` (Task 2).
- Produces: `CueStore` class:
  - `CueStore(url: str, vector_size: int)`
  - `async def ensure_collection(self) -> None` — idempotent create-if-missing.
  - `async def existing_indices(self, media_file_id: int) -> set[int]`
  - `async def upsert_cues(self, media_file_id: int, transcode_id: int, cues: list[Cue], vectors: list[list[float]]) -> None`
  - `async def trim_to(self, media_file_id: int, cue_count: int) -> None` — deletes any point for that video whose `sequence_index >= cue_count`.
  - `async def delete_media_file(self, media_file_id: int) -> None`
  - `CueStore.COLLECTION = "transcript_cues"`

- [ ] **Step 1: Write the failing tests**

`embeddings-service/tests/test_qdrant_store.py`:

```python
import pytest

from app.qdrant_store import CueStore
from app.vtt import Cue

VECTOR_SIZE = 8


def vector(seed: float) -> list[float]:
    return [seed] * VECTOR_SIZE


@pytest.fixture
async def store():
    store = CueStore(url="http://localhost:6333", vector_size=VECTOR_SIZE)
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
```

- [ ] **Step 2: Run to verify they fail**

```bash
cd embeddings-service && python -m pytest tests/test_qdrant_store.py -v
```

Expected: FAIL — `ModuleNotFoundError: No module named 'app.qdrant_store'`

- [ ] **Step 3: Implement**

`embeddings-service/app/qdrant_store.py`:

```python
import uuid

from qdrant_client import AsyncQdrantClient
from qdrant_client.models import (
    Distance,
    FieldCondition,
    Filter,
    FilterSelector,
    MatchRange,
    MatchValue,
    PointStruct,
    VectorParams,
)

from app.vtt import Cue

# Fixed namespace so the same (media_file_id, sequence_index) pair always
# produces the same point ID, across processes and restarts — this is what
# makes upserting a redelivered message safe rather than a duplicate.
_ID_NAMESPACE = uuid.UUID("2f3b6a3e-6b8e-4c8e-8f3a-8f3a8f3a8f3a")


def _point_id(media_file_id: int, sequence_index: int) -> str:
    return str(uuid.uuid5(_ID_NAMESPACE, f"{media_file_id}:{sequence_index}"))


class CueStore:
    COLLECTION = "transcript_cues"

    def __init__(self, url: str, vector_size: int):
        self.client = AsyncQdrantClient(url=url)
        self.vector_size = vector_size

    async def ensure_collection(self) -> None:
        collections = await self.client.get_collections()
        if self.COLLECTION in [c.name for c in collections.collections]:
            return
        await self.client.create_collection(
            collection_name=self.COLLECTION,
            vectors_config=VectorParams(size=self.vector_size, distance=Distance.COSINE),
        )

    async def existing_indices(self, media_file_id: int) -> set[int]:
        points, _ = await self.client.scroll(
            collection_name=self.COLLECTION,
            scroll_filter=self._media_file_filter(media_file_id),
            with_payload=True,
            with_vectors=False,
            limit=10_000,
        )
        return {point.payload["sequence_index"] for point in points}

    async def upsert_cues(self, media_file_id: int, transcode_id: int, cues: list[Cue], vectors: list[list[float]]) -> None:
        points = [
            PointStruct(
                id=_point_id(media_file_id, cue.sequence_index),
                vector=vector,
                payload={
                    "media_file_id": media_file_id,
                    "transcode_id": transcode_id,
                    "sequence_index": cue.sequence_index,
                    "text": cue.text,
                    "start": cue.start,
                    "end": cue.end,
                },
            )
            for cue, vector in zip(cues, vectors)
        ]
        if points:
            await self.client.upsert(collection_name=self.COLLECTION, points=points)

    async def trim_to(self, media_file_id: int, cue_count: int) -> None:
        await self.client.delete(
            collection_name=self.COLLECTION,
            points_selector=FilterSelector(
                filter=Filter(
                    must=[
                        FieldCondition(key="media_file_id", match=MatchValue(value=media_file_id)),
                        FieldCondition(key="sequence_index", range=MatchRange(gte=cue_count)),
                    ]
                )
            ),
        )

    async def delete_media_file(self, media_file_id: int) -> None:
        await self.client.delete(
            collection_name=self.COLLECTION,
            points_selector=FilterSelector(filter=self._media_file_filter(media_file_id)),
        )

    def _media_file_filter(self, media_file_id: int) -> Filter:
        return Filter(must=[FieldCondition(key="media_file_id", match=MatchValue(value=media_file_id))])
```

- [ ] **Step 4: Run to verify they pass**

```bash
docker compose up -d qdrant
cd embeddings-service && python -m pytest tests/test_qdrant_store.py -v
```

Expected: `5 passed`

- [ ] **Step 5: Commit**

```bash
git add embeddings-service/app/qdrant_store.py embeddings-service/tests/test_qdrant_store.py
git commit -m "Add Qdrant store with idempotent upsert and filter-delete"
```

---

### Task 5: RabbitMQ topology — retry and dead-letter

**Files:**
- Create: `embeddings-service/app/events.py`
- Test: `embeddings-service/tests/test_events.py`

**Interfaces:**
- Produces:
  - `MAX_ATTEMPTS = 5`
  - `async def declare_topology(channel) -> None` — declares `cohortly.events` (idempotent re-declare), the two main queues, their `.retry` and `.dead` queues, and all bindings.
  - `def attempts(message) -> int` — reads the `x-death` header's count (0 if absent).
  - `async def consume(channel, queue_name: str, handler: Callable[[dict], Awaitable[None]]) -> None` — runs one queue's consume loop: parses the JSON body, calls `handler(body)`; on success, acks; on any exception, if `attempts(message) >= MAX_ATTEMPTS - 1` rejects into the `.dead` queue (no requeue), otherwise nacks (no requeue — the queue's own `x-dead-letter-exchange` routes it into the retry cycle).

- [ ] **Step 1: Write the failing tests**

`embeddings-service/tests/test_events.py`:

```python
import asyncio
import json

import aio_pika
import pytest

from app.events import MAX_ATTEMPTS, consume, declare_topology

AMQP_URL = "amqp://guest:guest@localhost:5672"


@pytest.fixture
async def channel():
    connection = await aio_pika.connect_robust(AMQP_URL)
    channel = await connection.channel()
    await declare_topology(channel)
    yield channel
    await connection.close()


async def publish(channel, routing_key: str, body: dict):
    exchange = await channel.get_exchange("cohortly.events")
    await exchange.publish(aio_pika.Message(body=json.dumps(body).encode()), routing_key=routing_key)


@pytest.mark.asyncio
async def test_a_successful_handler_acks_and_the_message_is_gone(channel):
    seen = []
    await publish(channel, "transcript.ready", {"n": 1})

    task = asyncio.create_task(consume(channel, "transcript_ready", lambda body: seen.append(body) or _ok()))
    await asyncio.sleep(0.5)
    task.cancel()

    assert seen == [{"n": 1}]


@pytest.mark.asyncio
async def test_a_failing_handler_retries_and_does_not_leak_into_the_other_queue(channel):
    ready_seen, deleted_seen = [], []
    await publish(channel, "transcript.ready", {"n": 2})

    async def failing(body):
        ready_seen.append(body)
        raise RuntimeError("boom")

    task = asyncio.create_task(consume(channel, "transcript_ready", failing))
    await asyncio.sleep(0.5)
    task.cancel()

    other_queue = await channel.get_queue("transcript_deleted")
    message = await other_queue.get(fail=False, timeout=1)

    assert len(ready_seen) == 1  # tried once so far; the redelivery happens after the 30s TTL, not tested here
    assert message is None  # the failed transcript.ready message never reached the unrelated queue


async def _ok():
    return None
```

- [ ] **Step 2: Run to verify they fail**

```bash
docker compose up -d rabbitmq
cd embeddings-service && python -m pytest tests/test_events.py -v
```

Expected: FAIL — `ModuleNotFoundError: No module named 'app.events'`

- [ ] **Step 3: Implement**

`embeddings-service/app/events.py`:

```python
import json
from typing import Awaitable, Callable

import aio_pika

EXCHANGE = "cohortly.events"
# A topic exchange, not fanout: a fanout retry exchange would deliver every
# queue's retries to every other queue's .retry queue too, since binding
# doesn't filter by routing key on a fanout. Using the same routing keys on
# a topic exchange keeps each event type's retries isolated to its own queue.
RETRY_EXCHANGE = "cohortly.retry"
RETRY_TTL_MS = 30_000
MAX_ATTEMPTS = 5

ROUTES = {"transcript_ready": "transcript.ready", "transcript_deleted": "transcript.deleted"}


async def declare_topology(channel) -> None:
    main_exchange = await channel.declare_exchange(EXCHANGE, aio_pika.ExchangeType.TOPIC, durable=True)
    retry_exchange = await channel.declare_exchange(RETRY_EXCHANGE, aio_pika.ExchangeType.TOPIC, durable=True)

    for queue_name, routing_key in ROUTES.items():
        main_queue = await channel.declare_queue(
            queue_name, durable=True, arguments={"x-dead-letter-exchange": RETRY_EXCHANGE}
        )
        await main_queue.bind(main_exchange, routing_key=routing_key)

        retry_queue = await channel.declare_queue(
            f"{queue_name}.retry",
            durable=True,
            arguments={
                "x-message-ttl": RETRY_TTL_MS,
                "x-dead-letter-exchange": "",
                "x-dead-letter-routing-key": queue_name,
            },
        )
        await retry_queue.bind(retry_exchange, routing_key=routing_key)

        await channel.declare_queue(f"{queue_name}.dead", durable=True)


def attempts(message: aio_pika.IncomingMessage) -> int:
    death = (message.headers or {}).get("x-death")
    if not death:
        return 0
    return int(death[0].get("count", 0))


async def consume(channel, queue_name: str, handler: Callable[[dict], Awaitable[None]]) -> None:
    queue = await channel.get_queue(queue_name)

    async with queue.iterator() as messages:
        async for message in messages:
            body = json.loads(message.body)
            try:
                await handler(body)
            except Exception:
                if attempts(message) >= MAX_ATTEMPTS - 1:
                    dead = await channel.get_queue(f"{queue_name}.dead")
                    await dead.default_exchange.publish(
                        aio_pika.Message(body=message.body), routing_key=dead.name
                    )
                    await message.ack()
                else:
                    await message.nack(requeue=False)
            else:
                await message.ack()
```

- [ ] **Step 4: Run to verify they pass**

```bash
cd embeddings-service && python -m pytest tests/test_events.py -v
```

Expected: `2 passed`

- [ ] **Step 5: Commit**

```bash
git add embeddings-service/app/events.py embeddings-service/tests/test_events.py
git commit -m "Add RabbitMQ retry and dead-letter topology"
```

---

### Task 6: Ingest handler (`transcript.ready`)

**Files:**
- Create: `embeddings-service/app/ingest.py`
- Test: `embeddings-service/tests/test_ingest.py`

**Interfaces:**
- Consumes: `Cue`, `parse_vtt` (Task 2); `Embedder` (Task 3); `CueStore` (Task 4).
- Produces: `async def handle_transcript_ready(body: dict, store: CueStore, embedder: Embedder, http_get: Callable[[str], Awaitable[str]]) -> None`. `http_get` fetches `captions_url`'s body as text — injectable so tests don't need a real HTTP server.

- [ ] **Step 1: Write the failing tests**

`embeddings-service/tests/test_ingest.py`:

```python
import pytest

from app.ingest import handle_transcript_ready
from app.qdrant_store import CueStore

VECTOR_SIZE = 8
VTT = "WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nHi.\n\n00:00:01.000 --> 00:00:02.000\nThere.\n"


def vector(seed: float) -> list[float]:
    return [seed] * VECTOR_SIZE


class FakeEmbedder:
    def __init__(self):
        self.calls = []

    async def embed(self, text: str) -> list[float]:
        self.calls.append(text)
        return vector(len(self.calls))


@pytest.fixture
async def store():
    store = CueStore(url="http://localhost:6333", vector_size=VECTOR_SIZE)
    await store.ensure_collection()
    yield store


async def fetch_vtt(_url: str) -> str:
    return VTT


@pytest.mark.asyncio
async def test_embeds_and_stores_every_cue(store: CueStore):
    body = {"media_file_id": 8001, "transcode_id": 1, "language": "en-US", "captions_url": "https://example/captions.vtt"}
    embedder = FakeEmbedder()

    await handle_transcript_ready(body, store, embedder, fetch_vtt)

    assert await store.existing_indices(8001) == {0, 1}
    assert embedder.calls == ["Hi.", "There."]
    await store.delete_media_file(8001)


@pytest.mark.asyncio
async def test_a_retry_only_re_embeds_cues_that_are_still_missing(store: CueStore):
    body = {"media_file_id": 8002, "transcode_id": 1, "language": "en-US", "captions_url": "https://example/captions.vtt"}
    # Simulate a first attempt that only got as far as cue 0.
    await store.upsert_cues(8002, 1, [__import__("app.vtt", fromlist=["Cue"]).Cue(sequence_index=0, text="Hi.", start=0.0, end=1.0)], [vector(9)])
    embedder = FakeEmbedder()

    await handle_transcript_ready(body, store, embedder, fetch_vtt)

    assert embedder.calls == ["There."]  # cue 0 was already there, only cue 1 was embedded
    assert await store.existing_indices(8002) == {0, 1}
    await store.delete_media_file(8002)


@pytest.mark.asyncio
async def test_a_shorter_re_transcription_trims_orphaned_cues(store: CueStore):
    from app.vtt import Cue

    media_file_id = 8003
    await store.upsert_cues(media_file_id, 1, [Cue(sequence_index=i, text=str(i), start=0.0, end=1.0) for i in range(5)], [vector(i) for i in range(5)])
    body = {"media_file_id": media_file_id, "transcode_id": 2, "language": "en-US", "captions_url": "https://example/captions.vtt"}

    await handle_transcript_ready(body, store, FakeEmbedder(), fetch_vtt)  # VTT here has only 2 cues

    assert await store.existing_indices(media_file_id) == {0, 1}
    await store.delete_media_file(media_file_id)


@pytest.mark.asyncio
async def test_an_unreachable_captions_url_raises_instead_of_silently_producing_nothing(store: CueStore):
    async def broken_fetch(_url: str) -> str:
        raise ConnectionError("connection refused")

    body = {"media_file_id": 8004, "transcode_id": 1, "language": "en-US", "captions_url": "https://example/captions.vtt"}

    with pytest.raises(ConnectionError):
        await handle_transcript_ready(body, store, FakeEmbedder(), broken_fetch)
```

- [ ] **Step 2: Run to verify they fail**

```bash
cd embeddings-service && python -m pytest tests/test_ingest.py -v
```

Expected: FAIL — `ModuleNotFoundError: No module named 'app.ingest'`

- [ ] **Step 3: Implement**

`embeddings-service/app/ingest.py`:

```python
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
```

- [ ] **Step 4: Run to verify they pass**

```bash
cd embeddings-service && python -m pytest tests/test_ingest.py -v
```

Expected: `4 passed`

- [ ] **Step 5: Commit**

```bash
git add embeddings-service/app/ingest.py embeddings-service/tests/test_ingest.py
git commit -m "Add the transcript.ready ingest handler"
```

---

### Task 7: Delete handler (`transcript.deleted`)

**Files:**
- Create: `embeddings-service/app/delete.py`
- Test: `embeddings-service/tests/test_delete.py`

**Interfaces:**
- Consumes: `CueStore` (Task 4).
- Produces: `async def handle_transcript_deleted(body: dict, store: CueStore) -> None`.

- [ ] **Step 1: Write the failing test**

`embeddings-service/tests/test_delete.py`:

```python
import pytest

from app.delete import handle_transcript_deleted
from app.qdrant_store import CueStore
from app.vtt import Cue

VECTOR_SIZE = 8


@pytest.fixture
async def store():
    store = CueStore(url="http://localhost:6333", vector_size=VECTOR_SIZE)
    await store.ensure_collection()
    yield store


@pytest.mark.asyncio
async def test_deletes_every_cue_for_the_media_file(store: CueStore):
    media_file_id = 7001
    await store.upsert_cues(media_file_id, 1, [Cue(sequence_index=0, text="a", start=0.0, end=1.0)], [[0.1] * VECTOR_SIZE])

    await handle_transcript_deleted({"media_file_id": media_file_id}, store)

    assert await store.existing_indices(media_file_id) == set()


@pytest.mark.asyncio
async def test_deleting_a_media_file_with_nothing_ingested_does_not_raise(store: CueStore):
    await handle_transcript_deleted({"media_file_id": 999_998}, store)
```

- [ ] **Step 2: Run to verify it fails**

```bash
cd embeddings-service && python -m pytest tests/test_delete.py -v
```

Expected: FAIL — `ModuleNotFoundError: No module named 'app.delete'`

- [ ] **Step 3: Implement**

`embeddings-service/app/delete.py`:

```python
from app.qdrant_store import CueStore


async def handle_transcript_deleted(body: dict, store: CueStore) -> None:
    await store.delete_media_file(body["media_file_id"])
```

- [ ] **Step 4: Run to verify it passes**

```bash
cd embeddings-service && python -m pytest tests/test_delete.py -v
```

Expected: `2 passed`

- [ ] **Step 5: Commit**

```bash
git add embeddings-service/app/delete.py embeddings-service/tests/test_delete.py
git commit -m "Add the transcript.deleted handler"
```

---

### Task 8: Wire the consumers into the FastAPI app

**Files:**
- Create: `embeddings-service/app/config.py`
- Modify: `embeddings-service/app/main.py`
- Test: `embeddings-service/tests/test_main_startup.py`

**Interfaces:**
- Consumes: everything from Tasks 3–7.
- Produces: on FastAPI startup, both consumers (Task 5's `consume`, wired to Task 6 and Task 7's handlers) run as background tasks; on shutdown, they're cancelled cleanly.

- [ ] **Step 1: Write the failing test**

`embeddings-service/tests/test_main_startup.py`:

```python
import importlib

import pytest


def test_config_requires_google_api_key(monkeypatch):
    monkeypatch.delenv("GOOGLE_API_KEY", raising=False)

    with pytest.raises(KeyError):
        from app import config
        importlib.reload(config)


def test_config_defaults_the_vector_size_to_768(monkeypatch):
    monkeypatch.setenv("GOOGLE_API_KEY", "test-key")
    monkeypatch.delenv("EMBEDDING_VECTOR_SIZE", raising=False)

    from app import config
    importlib.reload(config)

    assert config.VECTOR_SIZE == 768
```

- [ ] **Step 2: Run to verify it fails**

```bash
cd embeddings-service && python -m pytest tests/test_main_startup.py -v
```

Expected: FAIL — `ModuleNotFoundError: No module named 'app.config'` (this task's own module, not created until Step 3).

- [ ] **Step 3: Implement**

`embeddings-service/app/config.py`:

```python
import os

RABBITMQ_URL = os.environ.get("RABBITMQ_URL", "amqp://guest:guest@localhost:5672")
QDRANT_URL = os.environ.get("QDRANT_URL", "http://localhost:6333")
GOOGLE_API_KEY = os.environ["GOOGLE_API_KEY"]
VECTOR_SIZE = int(os.environ.get("EMBEDDING_VECTOR_SIZE", "768"))  # confirmed in Task 3, Step 5
```

`embeddings-service/app/main.py`:

```python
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
```

- [ ] **Step 4: Run to verify it passes**

```bash
cd embeddings-service && python -m pytest tests/test_main_startup.py -v
```

Expected: `2 passed`

- [ ] **Step 5: Prove the real wiring works — the consumer tasks actually start**

Unit-testing an async lifespan's background tasks reliably is more trouble than it is worth; the real proof is running it for real, which the automated tests above don't cover.

```bash
docker compose up -d --build embeddings-service rabbitmq qdrant
sleep 2
curl -s http://localhost:8100/health
docker compose logs embeddings-service --tail 20
```

Expected: `{"status":"ok"}`, and the logs show no startup exception (a connection error to RabbitMQ or Qdrant here means Step 3's `lifespan` isn't finding them at the configured URLs — check `docker-compose.yml`'s `RABBITMQ_URL`/`QDRANT_URL` values from Task 1 use the service names `rabbitmq`/`qdrant`, not `localhost`, since this runs inside Docker's network).

- [ ] **Step 6: Run the whole test suite together**

```bash
cd embeddings-service && GOOGLE_API_KEY=test-key python -m pytest -v
```

Expected: all tests from Tasks 1–8 pass.

- [ ] **Step 7: Commit**

```bash
git add embeddings-service/app/config.py embeddings-service/app/main.py embeddings-service/tests/test_main_startup.py
git commit -m "Wire both consumers into the FastAPI app's lifespan"
```

---

### Task 9: Rails side — publish `transcript.deleted`

**Files:**
- Modify: `app/models/media_file.rb`
- Test: `spec/models/media_file_spec.rb`

**Interfaces:**
- Consumes: `Video::TranscriptEvents.publish` and `Video::NotificationError` (already exist).
- Produces: `start_transcode!` publishes `transcript.deleted` for its own `id` whenever it supersedes a previous transcode.

- [ ] **Step 1: Write the failing test**

Add to `spec/models/media_file_spec.rb`, inside the existing `describe "video upload hook"` block (or its own new `describe` block if that one has closed):

```ruby
  describe "#start_transcode!" do
    it "publishes transcript.deleted for its own media_file_id when it supersedes a previous attempt" do
      media_file = MediaFile.create!(status: "processing")
      media_file.start_transcode!("uploads/#{media_file.id}/first.mp4")

      expect(Video::TranscriptEvents).to receive(:publish)
        .with(Video::TranscriptEvents::DELETED_ROUTING_KEY, { media_file_id: media_file.id })

      media_file.start_transcode!("uploads/#{media_file.id}/second.mp4")
    end

    it "does not publish transcript.deleted on the very first transcode (nothing to delete yet)" do
      media_file = MediaFile.create!(status: "processing")

      expect(Video::TranscriptEvents).not_to receive(:publish)

      media_file.start_transcode!("uploads/#{media_file.id}/first.mp4")
    end
  end
```

- [ ] **Step 2: Run to verify it fails**

```bash
bundle exec rspec spec/models/media_file_spec.rb -e "start_transcode!"
```

Expected: FAIL — `uninitialized constant Video::TranscriptEvents::DELETED_ROUTING_KEY` (only `READY`-shaped constants exist so far on the Ruby side; this task adds the deleted one).

- [ ] **Step 3: Add the routing key constant**

In `app/services/video/transcript_events.rb`, next to the existing `READY_ROUTING_KEY`:

```ruby
    READY_ROUTING_KEY = "transcript.ready"
    DELETED_ROUTING_KEY = "transcript.deleted"
```

- [ ] **Step 4: Publish it from `start_transcode!`**

In `app/models/media_file.rb`:

```ruby
  def start_transcode!(source_key)
    transcode = nil
    had_previous = transcodes.exists?(status: Transcode::ACTIVE + [ "ready" ])
    transaction do
      transcodes.where(status: Transcode::ACTIVE + [ "ready" ]).update_all(status: "superseded", updated_at: Time.current)
      transcode = transcodes.create!(source_key:, started_at: Time.current)
      update!(current_transcode: transcode, source_key:, status: "processing", hls_key: nil, failure_reason: nil)
    end
    PlanTranscodeJob.perform_later(transcode)
    publish_transcript_deleted if had_previous
    transcode
  end
```

Add to the `private` section:

```ruby
  # No polling guard and no idempotency-tracking column needed here, unlike
  # NotifyTranscriptReadyJob: the moment of superseding is known synchronously,
  # and deleting an already-deleted media_file_id in Qdrant is a harmless no-op.
  def publish_transcript_deleted
    Video::TranscriptEvents.publish(Video::TranscriptEvents::DELETED_ROUTING_KEY, media_file_id: id)
  rescue Video::NotificationError => e
    Rails.logger.warn("Could not publish transcript.deleted for media_file #{id}: #{e.message}")
  end
```

- [ ] **Step 5: Run to verify it passes**

```bash
bundle exec rspec spec/models/media_file_spec.rb spec/services/video/transcript_events_spec.rb
```

Expected: `0 failures`

- [ ] **Step 6: Run the full Ruby suite**

```bash
bundle exec rspec
```

Expected: `0 failures`

- [ ] **Step 7: Commit**

```bash
git add app/services/video/transcript_events.rb app/models/media_file.rb spec/models/media_file_spec.rb
git commit -m "Publish transcript.deleted from MediaFile#start_transcode!"
```

---

### Task 10: Idempotency stress test, and a real end-to-end check

**Files:**
- Test: `embeddings-service/tests/test_idempotency.py`

**Interfaces:**
- Consumes: everything from Tasks 4 and 6.

- [ ] **Step 1: Write the test**

`embeddings-service/tests/test_idempotency.py`:

```python
import asyncio

import pytest

from app.ingest import handle_transcript_ready
from app.qdrant_store import CueStore

VECTOR_SIZE = 8
VTT = "\n\n".join(
    ["WEBVTT"] + [f"00:00:{i:02d}.000 --> 00:00:{i + 1:02d}.000\ncue {i}" for i in range(20)]
) + "\n"


class FakeEmbedder:
    async def embed(self, text: str) -> list[float]:
        return [float(len(text))] * VECTOR_SIZE


async def fetch_vtt(_url: str) -> str:
    return VTT


@pytest.mark.asyncio
async def test_delivering_the_same_message_concurrently_twice_never_duplicates():
    store = CueStore(url="http://localhost:6333", vector_size=VECTOR_SIZE)
    await store.ensure_collection()
    media_file_id = 6001
    body = {"media_file_id": media_file_id, "transcode_id": 1, "language": "en-US", "captions_url": "https://example/x.vtt"}

    await asyncio.gather(
        handle_transcript_ready(body, store, FakeEmbedder(), fetch_vtt),
        handle_transcript_ready(body, store, FakeEmbedder(), fetch_vtt),
    )

    assert await store.existing_indices(media_file_id) == set(range(20))
    await store.delete_media_file(media_file_id)
```

- [ ] **Step 2: Run it**

```bash
docker compose up -d qdrant
cd embeddings-service && python -m pytest tests/test_idempotency.py -v
```

Expected: `1 passed`. If it fails, the fix belongs in Task 4's `upsert_cues` (deterministic IDs) or Task 6's missing-cues check — not in this test.

- [ ] **Step 3: Run everything together**

```bash
cd embeddings-service && GOOGLE_API_KEY=test-key python -m pytest -v
cd .. && bundle exec rspec
```

Expected: all green in both.

- [ ] **Step 4: Commit**

```bash
git add embeddings-service/tests/test_idempotency.py
git commit -m "Add an idempotency stress test for concurrent redelivery"
```

- [ ] **Step 5: Manual end-to-end check**

```bash
# Turn on real event publishing on the Rails side, and start everything:
echo "TRANSCRIPT_EVENTS_ENABLED=true" >> .env
docker compose up -d --build
bundle exec sidekiq &   # in a second terminal is fine too
bin/dev
```

Upload a short video with audio through the app (same as previous phase-5 manual checks), with `TRANSCRIPTION_ENABLED=true` and a real `GOOGLE_API_KEY` also set in `.env` (captions must exist for `transcript.ready` to fire at all).

Watch `docker compose logs -f embeddings-service`. Expected: once the video's captions are written, a log line shows the ingest handler running, then:

```bash
curl -s -X POST http://localhost:6333/collections/transcript_cues/points/scroll \
  -H "Content-Type: application/json" \
  -d '{"filter": {"must": [{"key": "media_file_id", "match": {"value": <the media_file's id>}}]}, "limit": 50}'
```

Expected: one point per subtitle cue, each with `text`, `start`, `end`, and matching `sequence_index` values.

Then replace that video with a different upload and confirm the same query returns zero points for the old `media_file_id` — `transcript.deleted` worked.
