from app.qdrant_store import CueStore


async def handle_transcript_deleted(body: dict, store: CueStore) -> None:
    await store.delete_media_file(body["media_file_id"])
