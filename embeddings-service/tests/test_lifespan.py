import asyncio

import pytest

from app import main
from app.messaging import consumers


class FakeConnection:
    def __init__(self):
        self.closed = False

    async def channel(self):
        return "channel"

    async def close(self):
        self.closed = True


class FakeStore:
    def __init__(self, **_kwargs):
        pass

    async def ensure_collection(self):
        pass


@pytest.fixture
def started_consumers(monkeypatch):
    """Replaces everything lifespan talks to, and records the consumer loops it starts."""
    started: dict[str, asyncio.Task] = {}
    connection = FakeConnection()

    async def fake_consume(_channel, queue_name, _handler):
        started[queue_name] = asyncio.current_task()
        await asyncio.Event().wait()  # like the real loop: never finishes on its own

    async def fake_connect(_url):
        return connection

    async def fake_declare_topology(_channel):
        pass

    monkeypatch.setattr(main, "CueStore", FakeStore)
    monkeypatch.setattr(main, "Embedder", lambda **_kwargs: "embedder")
    monkeypatch.setattr(main, "Generator", lambda **_kwargs: "generator")
    monkeypatch.setattr(main.aio_pika, "connect_robust", fake_connect)
    monkeypatch.setattr(main, "declare_topology", fake_declare_topology)
    monkeypatch.setattr(consumers, "consume", fake_consume)
    return started, connection


async def test_start_consumers_starts_one_loop_per_queue(started_consumers):
    started, _connection = started_consumers

    tasks = consumers.start_consumers("channel", FakeStore(), "embedder")
    await asyncio.sleep(0)  # let the loops begin

    assert set(started) == {"transcript_ready", "transcript_deleted", "assignment_published"}
    assert set(tasks) == set(started.values())

    for task in tasks:
        task.cancel()
    await asyncio.gather(*tasks, return_exceptions=True)


async def test_lifespan_stops_the_consumers_and_closes_the_connection_on_shutdown(started_consumers):
    started, connection = started_consumers

    async with main.lifespan(main.app):
        await asyncio.sleep(0)
        assert not any(task.done() for task in started.values())
        assert not connection.closed

    assert all(task.cancelled() for task in started.values())
    assert connection.closed


async def test_lifespan_still_cleans_up_when_the_server_exits_with_an_error(started_consumers):
    started, connection = started_consumers

    with pytest.raises(RuntimeError):
        async with main.lifespan(main.app):
            await asyncio.sleep(0)
            raise RuntimeError("server crashed")

    assert all(task.cancelled() for task in started.values())
    assert connection.closed
