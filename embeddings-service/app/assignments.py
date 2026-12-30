from app.embeddings import Embedder
from app.qdrant_store import CueStore
from app.sections import split_sections


async def handle_assignment_published(body: dict, store: CueStore, embedder: Embedder) -> None:
    sections = split_sections(body["html"])
    vectors = []
    for section in sections:
        text = f"{body['title']}\n{section['heading']}\n{section['text']}"
        vectors.append(await embedder.embed(text))

    await store.save_sections(
        activity_id=body["activity_id"],
        chapter_id=body["chapter_id"],
        title=body["title"],
        sections=sections,
        vectors=vectors,
    )
