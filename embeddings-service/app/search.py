from app.embeddings import Embedder
from app.generation import Generator
from app.qdrant_store import CueStore

TOP_K = 5  # how many matching cues a search returns
NOTHING_FOUND = "I couldn't find anything relevant."


async def answer_question(
    media_file_id: int, question: str, store: CueStore, embedder: Embedder, generator: Generator
) -> dict:
    """The answer to a question about one recording, and the cues it came from."""
    sources = await store.search(media_file_id, await embedder.embed(question), limit=TOP_K)
    if not sources:  # no transcript, so there's nothing to answer from
        return {"answer": NOTHING_FOUND, "sources": []}

    # One cue is only a few seconds of speech, so the model also gets the cue
    # before and after each match.
    matches = [source["sequence_index"] for source in sources]
    nearby = {index + offset for index in matches for offset in (-1, 0, 1)}
    context = passages(await store.cues_at(media_file_id, nearby))

    return {"answer": await generator.answer(question, context), "sources": sources}


def passages(cues: list[dict]) -> list[str]:
    """Joins cues that follow each other into one text, and starts a new one
    at every gap. Expects them in spoken order, as CueStore.cues_at returns them."""
    groups: list[list[dict]] = []
    for cue in cues:
        if groups and cue["sequence_index"] == groups[-1][-1]["sequence_index"] + 1:
            groups[-1].append(cue)
        else:
            groups.append([cue])
    return [" ".join(cue["text"] for cue in group) for group in groups]
