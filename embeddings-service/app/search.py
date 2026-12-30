from collections.abc import Sequence

from app.embeddings import Embedder
from app.generation import Generator
from app.qdrant_store import CueStore

TOP_K = 5  # how many matching cues and assignment sections a search returns
NOTHING_FOUND = "I couldn't find anything relevant."


async def answer_question(
    media_file_id: int,
    question: str,
    store: CueStore,
    embedder: Embedder,
    generator: Generator,
    activity_ids: Sequence[int] = (),
) -> dict:
    """The answer to a question about one recording and these assignments, and
    the cues and assignment sections it came from."""
    sources = await store.search(media_file_id, await embedder.embed(question), limit=TOP_K, activity_ids=activity_ids)
    if not sources:  # no transcript or assignment, so there's nothing to answer from
        return {"answer": NOTHING_FOUND, "sources": []}

    context = []
    # One cue is only a few seconds of speech, so the model also gets the cue
    # before and after each match.
    matches = [source["sequence_index"] for source in sources if "sequence_index" in source]
    if matches:
        nearby = {index + offset for index in matches for offset in (-1, 0, 1)}
        context += passages(await store.cues_at(media_file_id, nearby))
    context += [assignment_passage(source) for source in sources if "activity_id" in source]

    return {"answer": await generator.answer(question, context), "sources": sources}


def assignment_passage(section: dict) -> str:
    """Says which assignment it's from: two of them can both have "Rules"."""
    return f'From the assignment "{section["title"]}", {section["heading"]}: {section["text"]}'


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
