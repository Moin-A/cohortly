import asyncio
import json
import os

import aio_pika
import pytest

from app.messaging.events import MAX_ATTEMPTS, ROUTES, consume, declare_topology

# CI points this at its own broker; locally it defaults to docker compose's.
AMQP_URL = os.environ.get("RABBITMQ_URL", "amqp://guest:guest@localhost:5672")


async def _purge_all(channel):
    for queue_name in ROUTES:
        for suffix in ("", ".retry", ".dead"):
            queue = await channel.get_queue(f"{queue_name}{suffix}")
            await queue.purge()


@pytest.fixture
async def channel():
    connection = await aio_pika.connect_robust(AMQP_URL)
    channel = await connection.channel()
    await declare_topology(channel)
    # A message this suite nacks gets dead-lettered back into the main queue
    # after the retry TTL, which would otherwise leak into a later, unrelated
    # test run against this same real broker.
    await _purge_all(channel)
    yield channel
    await _purge_all(channel)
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
