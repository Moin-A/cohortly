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

async def test_ensure_embedding_are_saved_in_vector_databas(store, embedder):
    body = {
        "activity_id": 12,
        "chapter_id": 4,
        "title": "Essay 1",
        "html": "<h2>Brief</h2><p>Read this</p><h2>Rules</h2><p>No late work</p>",
     }

    await handle_assignment_published(body, store, embedder)

    points, _ = await store.client.scroll(collection_name=store.COLLECTION)
    saved = [point.payload for point in points]
    assignment = {"activity_id": 12, "chapter_id": 4, "title": "Essay 1"}
    assert len(saved) == 2
    assert {**assignment, "heading": "Brief", "text": "Read this"} in saved
    assert {**assignment, "heading": "Rules", "text": "No late work"} in saved

async def test_replace_sections_before_saving_it_to_vector_databse(store, embedder):
    essay = {"activity_id": 12, "chapter_id": 4, "title": "Essay 1"}
    quiz_prep = {"activity_id": 13, "chapter_id": 4, "title": "Quiz prep", "html": "<h2>Topics</h2><p>Hooks</p>"}
    old = {**essay, "html": "<h2>Brief</h2><p>Read this</p><h2>Late work</h2><p>Until Sunday</p>"}
    new = {**essay, "html": "<h2>Brief</h2><p>Read this twice</p>"}

    await handle_assignment_published(quiz_prep, store, embedder)
    await handle_assignment_published(old, store, embedder)
    await handle_assignment_published(new, store, embedder)

    points, _ = await store.client.scroll(collection_name=store.COLLECTION)
    # The old essay is gone; the other assignment is still there.
    assert sorted(point.payload["text"] for point in points) == ["Hooks", "Read this twice"]
