import asyncio
from typing import Awaitable, Callable

import httpx

Client = Callable[[str, str], Awaitable[list[float]]]


class Embedder:
    MODEL = "gemini-embedding-001"  # text-embedding-004 was retired by Google; confirmed working 2026-10-05
    ENDPOINT = f"https://generativelanguage.googleapis.com/v1beta/models/{MODEL}:embedContent"
    # Most requests that may be waiting on Google at once. The server creates
    # one Embedder at startup (main.lifespan), so this is one limit for the
    # whole process, shared by every message being handled.
    CONCURRENCY = 8

    def __init__(self, api_key: str, client: Client | None = None):
        self.api_key = api_key
        self.client = client or self._real_call
        self._slots = asyncio.Semaphore(self.CONCURRENCY)

    async def embed(self, text: str) -> list[float]:
        async with self._slots:  # waits here when CONCURRENCY requests are already out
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
