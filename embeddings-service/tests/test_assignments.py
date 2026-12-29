from app.assignments import handle_assignment_published
from unittest.mock import AsyncMock

import pytest

from app.assignments import handle_assignment_published
from qdrant_helpers import vector

from app.assignments import handle_assignment_published


async def tests_embeds_every_section(store, embedder):
    body = {
    "activity_id": 12,
    "chapter_id": 4,
    "title": "Essay 1",
    "html": "<h2>Brief</h2><p>Read this</p><h2>Rules</h2><p>No late work</p>",
     }

    await handle_assignment_published(body, store, embedder)


    embedder.embed.assert_any_await("Essay 1\nBrief\nRead this")
    embedder.embed.assert_any_await("Essay 1\nRules\nNo late work")
    assert embedder.embed.await_count == 2