import asyncio

from app.sections import split_sections


async def handle_assignment_published(body, store, embedder):
    sections = split_sections(body["html"])
    for section in sections:
      text = f"{body["title"]}\n{section["heading"]}\n{section['text']}"
      await embedder.embed(text)