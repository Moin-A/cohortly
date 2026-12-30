## pytest passes in fixtures by name

Write a name like `store` in a test's brackets, and pytest looks for a fixture with that name, runs it, and passes the result in. There's no import.

```python
# tests/conftest.py
@pytest.fixture
async def store():
    ...
    yield store

# tests/test_assignments.py
async def test_embeds_every_section(store):   # pytest passes the store in
```

It only works for fixtures (`@pytest.fixture`). For any other name, the test stops with `fixture '...' not found`. Normal functions, like `vector`, have to be imported.
