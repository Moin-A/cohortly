# pytest loads this file automatically. Any test in this folder can use the
# fixtures below just by naming them as a parameter, with no import needed.
import pytest
from qdrant_client import AsyncQdrantClient

from app.qdrant_store import CueStore
from qdrant_helpers import VECTOR_SIZE


@pytest.fixture
async def store():
    """A fresh, empty in-memory Qdrant for each test that asks for it."""
    store = CueStore(vector_size=VECTOR_SIZE, client=AsyncQdrantClient(location=":memory:"))
    await store.ensure_collection()
    yield store
