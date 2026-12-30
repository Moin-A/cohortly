import pytest

from app.qdrant_store import CueStore
from app.vtt import Cue
from qdrant_helpers import axis, vector


@pytest.mark.asyncio
async def test_upsert_then_read_back_and_delete(store: CueStore):
    media_file_id, transcode_id = 9001, 1
    cues = [Cue(sequence_index=0, text="a", start=0.0, end=1.0), Cue(sequence_index=1, text="b", start=1.0, end=2.0)]

    await store.upsert_cues(media_file_id, transcode_id, cues, [vector(0.1), vector(0.2)])

    assert await store.existing_indices(media_file_id) == {0, 1}

    await store.delete_media_file(media_file_id)

    assert await store.existing_indices(media_file_id) == set()


@pytest.mark.asyncio
async def test_upserting_the_same_cue_twice_does_not_duplicate(store: CueStore):
    media_file_id = 9002
    cue = [Cue(sequence_index=0, text="a", start=0.0, end=1.0)]

    await store.upsert_cues(media_file_id, 1, cue, [vector(0.1)])
    await store.upsert_cues(media_file_id, 1, cue, [vector(0.1)])  # redelivered

    assert await store.existing_indices(media_file_id) == {0}
    await store.delete_media_file(media_file_id)


@pytest.mark.asyncio
async def test_a_single_cue_video_has_no_neighbors(store: CueStore):
    media_file_id = 9003
    await store.upsert_cues(media_file_id, 1, [Cue(sequence_index=0, text="only", start=0.0, end=1.0)], [vector(0.1)])

    assert await store.existing_indices(media_file_id) == {0}  # no -1 or 1 present, and nothing errors
    await store.delete_media_file(media_file_id)


@pytest.mark.asyncio
async def test_trim_to_removes_orphaned_higher_indexed_cues(store: CueStore):
    media_file_id = 9004
    cues = [Cue(sequence_index=i, text=str(i), start=float(i), end=float(i + 1)) for i in range(5)]
    await store.upsert_cues(media_file_id, 1, cues, [vector(i) for i in range(5)])

    await store.trim_to(media_file_id, cue_count=3)

    assert await store.existing_indices(media_file_id) == {0, 1, 2}
    await store.delete_media_file(media_file_id)


@pytest.mark.asyncio
async def test_deleting_a_media_file_that_was_never_ingested_is_a_no_op(store: CueStore):
    await store.delete_media_file(999_999)  # must not raise


@pytest.mark.asyncio
async def test_search_returns_the_closest_cues_from_one_video_only(store: CueStore):
    budget = Cue(sequence_index=0, text="the budget was approved", start=45.2, end=48.1)
    lunch = Cue(sequence_index=1, text="let's break for lunch", start=50.0, end=52.0)
    await store.upsert_cues(3, 1, [budget, lunch], [axis(0), axis(1)])
    # A perfect match, but in a different video, so it must never come back.
    await store.upsert_cues(4, 1, [Cue(sequence_index=0, text="video 4 budget", start=0.0, end=1.0)], [axis(0)])

    hits = await store.search(3, axis(0), limit=2)

    assert [hit["text"] for hit in hits] == ["the budget was approved", "let's break for lunch"]
    assert {hit["media_file_id"] for hit in hits} == {3}
    assert hits[0]["start"] == budget.start
    assert hits[0]["score"] > hits[1]["score"]


async def test_cues_at_returns_those_cues_of_one_video_in_spoken_order(store: CueStore):
    cues = [Cue(sequence_index=i, text=f"cue {i}", start=float(i), end=i + 1.0) for i in range(5)]
    await store.upsert_cues(3, 7, cues, [vector(0.1)] * 5)
    await store.upsert_cues(4, 9, cues, [vector(0.1)] * 5)

    found = await store.cues_at(3, {4, 1, 2})

    assert [(cue["media_file_id"], cue["sequence_index"], cue["text"]) for cue in found] == [
        (3, 1, "cue 1"), (3, 2, "cue 2"), (3, 4, "cue 4"),
    ]


async def test_cues_at_skips_positions_that_do_not_exist(store: CueStore):
    await store.upsert_cues(3, 7, [Cue(sequence_index=0, text="only", start=0.0, end=1.0)], [vector(0.1)])

    assert [cue["text"] for cue in await store.cues_at(3, {-1, 0, 1})] == ["only"]


async def test_save_sections(store):
    sections = [{"heading": "Brief", "text": "Read this"}]

    await store.save_sections(activity_id=12, chapter_id=4, title="Essay 1", sections=sections, vectors=[vector(1)])

    points, _ = await store.client.scroll(collection_name=store.COLLECTION)
    assert len(points) == 1
    assert points[0].payload == {
        "activity_id": 12, "chapter_id": 4, "title": "Essay 1", "heading": "Brief", "text": "Read this",
    }


async def test_search_finds_only_the_assignments_it_is_given(store):
    await store.upsert_cues(3, 7, [Cue(sequence_index=0, text="the class", start=0.0, end=1.0)], [axis(0)])
    for activity_id in (12, 13):
        sections = [{"heading": "Rules", "text": f"assignment {activity_id}"}]
        await store.save_sections(activity_id=activity_id, chapter_id=4, title="Essay", sections=sections, vectors=[axis(0)])

    with_essay = await store.search(3, axis(0), limit=10, activity_ids=[12])
    class_only = await store.search(3, axis(0), limit=10)

    assert sorted(source["text"] for source in with_essay) == ["assignment 12", "the class"]
    assert [source["text"] for source in class_only] == ["the class"]
