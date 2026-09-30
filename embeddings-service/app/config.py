import os

RABBITMQ_URL = os.environ.get("RABBITMQ_URL", "amqp://guest:guest@localhost:5672")
QDRANT_URL = os.environ.get("QDRANT_URL", "http://localhost:6333")
GOOGLE_API_KEY = os.environ["GOOGLE_API_KEY"]
VECTOR_SIZE = int(os.environ.get("EMBEDDING_VECTOR_SIZE", "768"))  # text-embedding-004's documented size — unverified against the real API, see Task 3's ledger ruling
