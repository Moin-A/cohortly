from app.qdrant_store import CueStore
from app.search import NOTHING_FOUND, answer_question, passages
from app.vtt import Cue
from qdrant_helpers import axis


class FakeEmbedder:
    async def embed(self, _text: str) -> list[float]:
        return axis(0)


class FakeGenerator:
    def __init__(self):
        self.calls = []

    async def answer(self, question: str, passages: list[str]) -> str:
        self.calls.append((question, passages))
        return "the answer"


def cue(i: int) -> dict:
    return {"sequence_index": i, "text": f"cue {i}"}


async def add_cues(store: CueStore, matching: set[int], count: int = 12):
    """Cues 0..count-1 of video 3. Only the `matching` ones resemble the
    question, closest first in spoken order."""
    cues = [Cue(sequence_index=i, text=f"cue {i}", start=float(i), end=i + 1.0) for i in range(count)]
    await store.upsert_cues(3, 7, cues, [axis(0) if i in matching else axis(1) for i in range(count)])


def test_passages_joins_neighbouring_cues_and_splits_at_gaps():
    assert passages([cue(1), cue(2), cue(3), cue(7), cue(9), cue(10)]) == ["cue 1 cue 2 cue 3", "cue 7", "cue 9 cue 10"]


def test_passages_of_nothing_is_nothing():
    assert passages([]) == []


async def test_the_generator_gets_each_match_with_the_cue_before_and_after(store, monkeypatch):
    monkeypatch.setattr("app.search.TOP_K", 2)
    await add_cues(store, matching={3, 8})
    generator = FakeGenerator()

    result = await answer_question(3, "why?", store, FakeEmbedder(), generator)

    assert generator.calls == [("why?", ["cue 2 cue 3 cue 4", "cue 7 cue 8 cue 9"])]
    assert result["answer"] == "the answer"
    # Sources are only the matches: the neighbours are there for the model.
    assert sorted(source["sequence_index"] for source in result["sources"]) == [3, 8]


async def test_matches_next_to_each_other_are_not_repeated(store, monkeypatch):
    monkeypatch.setattr("app.search.TOP_K", 2)
    await add_cues(store, matching={0, 1})
    generator = FakeGenerator()

    await answer_question(3, "why?", store, FakeEmbedder(), generator)

    assert generator.calls == [("why?", ["cue 0 cue 1 cue 2"])]


async def test_a_video_without_cues_never_reaches_the_generator(store):
    generator = FakeGenerator()

    result = await answer_question(3, "why?", store, FakeEmbedder(), generator)

    assert result == {"answer": NOTHING_FOUND, "sources": []}
    assert generator.calls == []


async def add_rules(store: CueStore):
    sections = [{"heading": "Rules", "text": "No late work"}]
    await store.save_sections(activity_id=12, chapter_id=4, title="Essay 1", sections=sections, vectors=[axis(0)])


async def test_the_generator_also_gets_matching_assignment_sections(store, monkeypatch):
    monkeypatch.setattr("app.search.TOP_K", 2)
    await add_cues(store, matching={3})
    await add_rules(store)
    generator = FakeGenerator()

    await answer_question(3, "late?", store, FakeEmbedder(), generator, activity_ids=[12])

    assert generator.calls == [("late?", ["cue 2 cue 3 cue 4", 'From the assignment "Essay 1", Rules: No late work'])]


async def test_an_assignment_can_answer_when_the_class_has_no_transcript(store):
    await add_rules(store)
    generator = FakeGenerator()

    result = await answer_question(3, "late?", store, FakeEmbedder(), generator, activity_ids=[12])

    assert result["answer"] == "the answer"
    assert generator.calls == [("late?", ['From the assignment "Essay 1", Rules: No late work'])]
