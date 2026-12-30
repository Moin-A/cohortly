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

ROUTES = {
    "transcript_ready": "transcript.ready",
    "transcript_deleted": "transcript.deleted",
    "assignment_published": "assignment.published",
}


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
                    await channel.default_exchange.publish(
                        aio_pika.Message(body=message.body), routing_key=dead.name
                    )
                    await message.ack()
                else:
                    await message.nack(requeue=False)
            else:
                await message.ack()
