import httpx
import pytest

from app.generation import GenerationError, Generator


def gemini_says(*parts: dict, finish: str = "STOP") -> dict:
    return {"candidates": [{"content": {"parts": list(parts)}, "finishReason": finish}]}


def generator_answering(response: dict, sent: list | None = None) -> Generator:
    async def fake_client(body: dict, api_key: str) -> dict:
        if sent is not None:
            sent.append((body, api_key))
        return response

    return Generator(api_key="test-key", client=fake_client)


async def test_answer_sends_the_rules_the_passages_and_the_question():
    sent = []
    generator = generator_answering(gemini_says({"text": " Because React won't redraw. "}), sent)

    answer = await generator.answer("Why use the setter?", ["never change it directly", "call the set function"])

    assert answer == "Because React won't redraw."
    [(body, api_key)] = sent
    assert api_key == "test-key"
    assert "only the parts of the class transcript" in body["systemInstruction"]["parts"][0]["text"]
    message = body["contents"][0]["parts"][0]["text"]
    assert "never change it directly\n\ncall the set function" in message
    assert message.endswith("Why use the setter?")


async def test_answer_joins_text_parts_and_leaves_out_the_models_thinking():
    generator = generator_answering(
        gemini_says({"text": "let me think", "thought": True}, {"text": "First. "}, {"text": "Second."})
    )

    assert await generator.answer("q", ["p"]) == "First. Second."


@pytest.mark.parametrize(
    "response",
    [
        {"promptFeedback": {"blockReason": "SAFETY"}},  # question refused: no candidates at all
        {"candidates": [{"finishReason": "SAFETY"}]},  # answer refused: a candidate without content
        gemini_says({"text": "  "}),
    ],
    ids=["question blocked", "answer blocked", "blank"],
)
async def test_no_text_from_gemini_is_an_error(response):
    with pytest.raises(GenerationError):
        await generator_answering(response).answer("q", ["p"])


async def test_the_real_call_keeps_the_api_key_out_of_the_url(monkeypatch):
    # httpx puts the URL in its error messages, so a key there ends up in logs.
    requests = []

    def handler(request: httpx.Request) -> httpx.Response:
        requests.append(request)
        return httpx.Response(200, json=gemini_says({"text": "ok"}))

    real_client = httpx.AsyncClient
    monkeypatch.setattr(httpx, "AsyncClient", lambda **kw: real_client(transport=httpx.MockTransport(handler), **kw))

    assert await Generator(api_key="secret-key").answer("q", ["p"]) == "ok"
    [request] = requests
    assert Generator.MODEL in str(request.url)
    assert "secret-key" not in str(request.url)
    assert request.headers["x-goog-api-key"] == "secret-key"
