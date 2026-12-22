import os

RABBITMQ_URL = os.environ.get("RABBITMQ_URL", "amqp://guest:guest@localhost:5672")
QDRANT_URL = os.environ.get("QDRANT_URL", "http://localhost:6333")
GOOGLE_API_KEY = os.environ["GOOGLE_API_KEY"]
JWT_SECRET = os.environ.get("JWT_SECRET") or None  # the same one Rails has; without it nobody can search (app/auth.py)
VECTOR_SIZE = int(os.environ.get("EMBEDDING_VECTOR_SIZE", "3072"))  # gemini-embedding-001's real output size, confirmed against the live API on 2026-10-05 — text-embedding-004 (768-dim) was retired
CAPTIONS_URL_HOST = os.environ.get("CAPTIONS_URL_HOST") or None  # local-dev only, see app/url_rewrite.py
