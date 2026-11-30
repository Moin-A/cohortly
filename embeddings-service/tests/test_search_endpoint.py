from fastapi.testclient import TestClient

from app import main
from app.main import app


def test_search_returns_ok():
    client = TestClient(app)

    response = client.post("/media_files/3/search", json={"query": "what did they say about the budget"})

    assert response.status_code == 200


def test_search_returns_a_placeholder_answer_until_the_llm_is_wired_in():
    client = TestClient(app)

    response = client.post("/media_files/3/search", json={"query": "what did they say about the budget"})

    assert response.json() == {"answer": main.PLACEHOLDER_ANSWER, "sources": []}
