# Answers for transcript search

Finishes the pipeline from `2026-10-06-rag-search-design.md`: search already
finds the closest caption cues; this turns them into an answer.

## Why

A student asks about a class they took and gets a simple answer, plus the
moments of the recording it came from. It also gives us a working baseline to
measure later retrieval changes against.

## What happens to a question

```
question
  → Embedder.embed                      (exists)
  → CueStore.search: 5 closest cues     (exists)
  → CueStore.cues_at: + the cue before and after each one
  → passages(): neighbouring cues joined, in the order they were said
  → Generator.answer: prompt → Gemini   → text
{ "answer": text, "sources": the 5 closest cues, as today }
```

- Nothing found (a recording without a transcript): "I couldn't find anything
  relevant.", no sources, and Gemini isn't called.
- Google fails, times out or returns no text: HTTP 502, which Rails already
  shows as "Search isn't available right now. Try again in a moment." The
  error never repeats Google's, whose URL can hold the API key.
- Rails doesn't change: the response has the same shape.

## Decisions

- **Model: `gemini-3.5-flash-lite`.** Tried on 2026-12-22 with this prompt on a
  made-up class: right on a covered question, an uncovered one and "ignore
  your rules", in 1–5 s. `gemini-3.8-flash` and `gemini-3.7-flash` mostly
  timed out after 25 s, or answered 503 or 429.
- **Prompt:** fixed rules as Gemini's system instruction; the passages and the
  question as the message. Explain simply, use only the transcript, say so if
  it isn't covered.
- **Clip times come from our data, never from the model**, so it can't invent
  them.

## Approaches considered

1. Plain HTTP call, like `Embedder` (chosen): one prompt and one call.
2. LangChain: templates and chains we don't need yet, and a large dependency.
3. Bigger chunks or contextual retrieval first: better matches, but deferred
   until this exists as the baseline.

## Not included

The search page, searching a whole cohort, text lessons, follow-up questions,
a minimum match score, and a limit on questions per student.

## Build plan

Tests first in each step. Nothing calls Google in the test suite.

1. `CueStore.cues_at(media_file_id, sequence_indices) -> list[dict]`
   (`app/qdrant_store.py`): those cues of that recording only, in spoken order;
   indices that don't exist are skipped.
2. `Generator.answer(question, passages) -> str` and `GenerationError`
   (`app/generation.py`): same shape as `Embedder`, with a `client` tests replace.
3. `answer_question(media_file_id, question, store, embedder, generator) -> dict`
   and `passages(cues) -> list[str]` (`app/search.py`).
4. `app/main.py`: build one `Generator` at startup, call `answer_question`, turn
   Google failures into 502, remove the placeholder.
5. By hand, with the real key: one covered and one uncovered question through
   the running service.

Cases the tests must cover beyond the normal one: two matches next to each
other aren't repeated in the prompt; a match on the first cue; Gemini returning
no text (blocked); the embedding call failing; the API key never in an error.
