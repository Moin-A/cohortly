# Pattern cheat sheet

Read the problem, find the words that match in the table, then fill in that pattern.

| The problem says | Pattern |
|---|---|
| "given this, return that" | 1. Input → output |
| "it should call / send / notify ..." | 2. Check the call |
| "for each ...", "every ..." | 3. Check many calls |
| "it should save ..." | 4. Save, then read back |
| "it should fail when ..." | 5. Check the error |
| "same thing for these cases" | 6. One test, many inputs |
| "test this endpoint" | 7. Call the endpoint |
| "search should return these" (vector search) | 15. Choose the matches with axis vectors |
| "get one item" | 8. GET with a path parameter |
| "filter", "search", "page" | 9. Query parameters |
| "create", "send data" | 10. POST with a body |
| "several routes need the same thing" | 11. Depends |
| "only signed-in users" | 12. Protect a route |
| "open at start, close at the end" | 13. Lifespan |
| "call many slow things" | 14. gather |

## Testing

Every test has three steps: **prepare → run → check**.

An `async def` test needs `@pytest.mark.asyncio` above it, unless `pytest.ini` has `asyncio_mode = auto` (ours does).

### 1. Input → output

The function returns something and calls nobody else.

```python
def test_doubles_a_number():
    assert double(4) == 8
```

### 2. Check the call

The method returns nothing. Its job is to call something else, so check the call.

1. Make a fixture for each thing it needs, with a mock for the slow or paid ones.
2. Prepare the arguments.
3. `await` the method.
4. Check the mock was called with the required value.

```python
@pytest.fixture
def mailer():
    return AsyncMock()


async def test_sends_a_welcome(mailer):
    await welcome("Asha", mailer)

    mailer.send.assert_awaited_once_with("Welcome, Asha")
```

Write the required value **by hand**. If the test builds it with the same code as the method, a bug in that code passes unnoticed.

### 3. Check many calls

`assert_awaited_once_with` only works for one call. For more, look at the whole list.

```python
async def test_welcomes_everyone(mailer):
    await welcome_all(["Asha", "Ravi"], mailer)

    texts = [record.args[0] for record in mailer.send.await_args_list]
    assert texts == ["Welcome, Asha", "Welcome, Ravi"]
```

### 4. Save, then read back

Use a real store that lives in memory. Don't check how it saved, check what you can read afterwards.

```python
async def test_saves_a_note():
    store = MemoryStore()

    await add_note(1, "Buy milk", store)

    assert await store.get(1) == "Buy milk"
```

### 5. Check the error

`side_effect` makes a mock fail. The `with` block must contain the line that raises.

```python
async def test_fails_when_the_mailer_is_down(mailer):
    mailer.send.side_effect = ConnectionError("down")

    with pytest.raises(ConnectionError):
        await welcome("Asha", mailer)
```

### 6. One test, many inputs

```python
@pytest.mark.parametrize("number, expected", [(0, 0), (4, 8), (-1, -2)])
def test_doubles_every_number(number, expected):
    assert double(number) == expected
```

### 7. Call the endpoint

Swap the real dependencies for fakes, send a request, check the status and the JSON.

```python
@pytest.fixture
def client():
    app.dependency_overrides[get_notes] = lambda: {1: "Buy milk"}
    yield TestClient(app)
    app.dependency_overrides.clear()


def test_returns_a_note(client):
    response = client.get("/notes/1")

    assert response.status_code == 200
    assert response.json() == {"id": 1, "text": "Buy milk"}


def test_unknown_note_is_404(client):
    assert client.get("/notes/99").status_code == 404


def test_missing_text_is_422(client):
    assert client.post("/notes", json={}).status_code == 422
```

### 15. Choose the matches with axis vectors

A real embedding model gives fuzzy scores, so a test can't know what comes back. Give every item a
hand-picked vector instead: `axis(i)` points along one dimension (`embeddings-service/tests/qdrant_helpers.py`).

- Same axis as the question → perfect match (cosine 1).
- Different axis → no match (cosine 0).

So you decide in advance which items the search returns. It's ranking, not a filter: the `axis(0)`
items come first, and `limit` decides how many come back.

1. A fake embedder that returns `axis(0)` for every question.
2. Save the items you want found with `axis(0)`, and the rest with `axis(1)`.
3. Search, and check you got exactly the `axis(0)` ones (pattern 4: save, then read back).

```python
class FakeEmbedder:
    async def embed(self, _text):
        return axis(0)


async def test_finds_only_the_matching_cue(store):
    cues = [Cue(sequence_index=i, text=f"cue {i}", start=float(i), end=i + 1.0) for i in range(5)]
    vectors = [axis(0) if i == 3 else axis(1) for i in range(5)]
    await store.upsert_cues(3, 7, cues, vectors)

    found = await store.search(3, await FakeEmbedder().embed("why?"), limit=1)

    assert [cue["sequence_index"] for cue in found] == [3]
```

Real example: `add_cues(store, matching={3})` in `embeddings-service/tests/test_search.py`.

## FastAPI

### 8. GET with a path parameter

The name in `{}` and the argument name must match. The type is checked for you: `/notes/abc` answers 422.

```python
@app.get("/notes/{note_id}")
def show_note(note_id: int, notes: dict = Depends(get_notes)):
    if note_id not in notes:
        raise HTTPException(status_code=404, detail="Note not found")
    return {"id": note_id, "text": notes[note_id]}
```

### 9. Query parameters

An argument that isn't in the path is read from the URL: `/notes?search=milk&limit=5`. A default makes it optional.

```python
@app.get("/notes")
def list_notes(search: str = "", limit: int = 10, notes: dict = Depends(get_notes)):
    return [text for text in notes.values() if search in text][:limit]
```

### 10. POST with a body

A Pydantic model describes the JSON. Wrong or missing fields answer 422 before your code runs.

```python
class NewNote(BaseModel):
    text: str


@app.post("/notes", status_code=201)
def create_note(body: NewNote, notes: dict = Depends(get_notes)):
    note_id = max(notes, default=0) + 1
    notes[note_id] = body.text
    return {"id": note_id, "text": body.text}
```

### 11. Depends

FastAPI calls the function and passes you the result, like a fixture in pytest. Tests can swap it (pattern 7).

```python
def get_notes(request: Request) -> dict:
    return request.app.state.notes
```

### 12. Protect a route

The dependency raises 401, so the route never runs. Use `dependencies=[...]` when you don't need its result.

```python
def current_user(authorization: str | None = Header(default=None)) -> str:
    if authorization != "Bearer good-token":
        raise HTTPException(status_code=401, detail="Sign in first.")
    return "asha"


@app.get("/private", dependencies=[Depends(current_user)])
def private():
    return {"secret": 42}
```

Real apps check a signed token here: see `embeddings-service/app/auth.py`.

### 13. Lifespan

Before `yield` runs at start, after `yield` runs at shutdown. Pass it in: `FastAPI(lifespan=lifespan)`.

```python
@asynccontextmanager
async def lifespan(app: FastAPI):
    app.state.notes = {}
    yield
    app.state.notes.clear()
```

### 14. gather

Starts them all together and returns the results in the same order.

```python
async def embed_all(texts, embedder):
    return await asyncio.gather(*(embedder.embed(text) for text in texts))
```

## `async def` or `def`

| The function | Use |
|---|---|
| awaits something (Google, Qdrant, an async database) | `async def` |
| only works on data it already has | `def` |
| uses a slow library that isn't async (`requests`, `time.sleep`) | `def` for a route: FastAPI runs it in a thread |

A slow, non-async call inside `async def` stops the whole server until it finishes.

## Still to add

- Create, read, update and delete with a database
