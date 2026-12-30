import uuid
from collections.abc import Sequence

from qdrant_client import AsyncQdrantClient
from qdrant_client.models import (
    Distance,
    FieldCondition,
    Filter,
    FilterSelector,
    MatchAny,
    MatchValue,
    PointStruct,
    Range,
    VectorParams,
)

from app.vtt import Cue

# Fixed namespace so the same (media_file_id, sequence_index) pair always
# produces the same point ID, across processes and restarts — this is what
# makes upserting a redelivered message safe rather than a duplicate.
_ID_NAMESPACE = uuid.UUID("2f3b6a3e-6b8e-4c8e-8f3a-8f3a8f3a8f3a")


def _point_id(media_file_id: int, sequence_index: int) -> str:
    return str(uuid.uuid5(_ID_NAMESPACE, f"{media_file_id}:{sequence_index}"))


class CueStore:
    COLLECTION = "transcript_cues"

    def __init__(self, vector_size: int, url: str | None = None, client: AsyncQdrantClient | None = None):
        self.client = client or AsyncQdrantClient(url=url)
        self.vector_size = vector_size

    async def ensure_collection(self) -> None:
        collections = await self.client.get_collections()
        if self.COLLECTION in [c.name for c in collections.collections]:
            return
        await self.client.create_collection(
            collection_name=self.COLLECTION,
            vectors_config=VectorParams(size=self.vector_size, distance=Distance.COSINE),
        )

    async def existing_indices(self, media_file_id: int) -> set[int]:
        points, _ = await self.client.scroll(
            collection_name=self.COLLECTION,
            scroll_filter=self._media_file_filter(media_file_id),
            with_payload=True,
            with_vectors=False,
            limit=10_000,
        )
        return {point.payload["sequence_index"] for point in points}

    async def upsert_cues(
        self,
        media_file_id: int,
        transcode_id: int,
        cues: list[Cue],
        vectors: list[list[float]],
        chapter_id: int | None = None,  # None: the class wasn't planned in a chapter
    ) -> None:
        # Builds one Qdrant point per cue. zip() walks the two lists side by
        # side — first cue with first vector, second with second — so
        # `vectors` must be in the same order as `cues`. Same as:
        #
        #   points = []
        #   for i in range(len(cues)):
        #       points.append(PointStruct(id=..., vector=vectors[i], payload={...cues[i]...}))
        #
        # Each cue's sequence_index (its position in the transcript, assigned
        # by parse_vtt) is stored twice: inside the point's id, so re-saving
        # the same cue overwrites it instead of duplicating it, and in the
        # payload, so it can be read back and filtered on.
        points = [
            PointStruct(
                id=_point_id(media_file_id, cue.sequence_index),
                vector=vector,
                payload={
                    "media_file_id": media_file_id,
                    "transcode_id": transcode_id,
                    "chapter_id": chapter_id,
                    "sequence_index": cue.sequence_index,
                    "text": cue.text,
                    "start": cue.start,
                    "end": cue.end,
                },
            )
            for cue, vector in zip(cues, vectors)
        ]
        if points:
            await self.client.upsert(collection_name=self.COLLECTION, points=points)

    async def trim_to(self, media_file_id: int, cue_count: int) -> None:
        await self.client.delete(
            collection_name=self.COLLECTION,
            points_selector=FilterSelector(
                filter=Filter(
                    must=[
                        FieldCondition(key="media_file_id", match=MatchValue(value=media_file_id)),
                        FieldCondition(key="sequence_index", range=Range(gte=cue_count)),
                    ]
                )
            ),
        )

    async def delete_media_file(self, media_file_id: int) -> None:
        await self.client.delete(
            collection_name=self.COLLECTION,
            points_selector=FilterSelector(filter=self._media_file_filter(media_file_id)),
        )

    async def search(
        self, media_file_id: int, vector: list[float], limit: int, activity_ids: Sequence[int] = ()
    ) -> list[dict]:
        """The cues of one video, and the sections of these assignments,
        closest in meaning to `vector`, best match first. Each is its stored
        payload plus its cosine `score`."""
        # Never another video's cues, nor an assignment that wasn't named.
        allowed = [FieldCondition(key="media_file_id", match=MatchValue(value=media_file_id))]
        if activity_ids:
            allowed.append(FieldCondition(key="activity_id", match=MatchAny(any=list(activity_ids))))
        response = await self.client.query_points(
            collection_name=self.COLLECTION,
            query=vector,
            query_filter=Filter(should=allowed),  # should: any one of them
            limit=limit,
            with_payload=True,
        )
        return [{**point.payload, "score": point.score} for point in response.points]

    async def cues_at(self, media_file_id: int, sequence_indices: set[int]) -> list[dict]:
        """The cues of one video at these positions, in the order they were
        said. Positions the video doesn't have are skipped."""
        points, _ = await self.client.scroll(
            collection_name=self.COLLECTION,
            scroll_filter=Filter(
                must=[
                    FieldCondition(key="media_file_id", match=MatchValue(value=media_file_id)),
                    FieldCondition(key="sequence_index", match=MatchAny(any=sorted(sequence_indices))),
                ]
            ),
            with_payload=True,
            with_vectors=False,
            limit=len(sequence_indices),
        )
        return sorted((point.payload for point in points), key=lambda cue: cue["sequence_index"])

    def _media_file_filter(self, media_file_id: int) -> Filter:
        return Filter(must=[FieldCondition(key="media_file_id", match=MatchValue(value=media_file_id))])

    async def save_sections(
        self, *, activity_id: int, chapter_id: int, title: str, sections: list[dict], vectors: list[list[float]]
    ) -> None:
        """Saves an assignment's sections, one point each, in place of the ones
        from the last time it was published."""
        await self.client.delete(
            collection_name=self.COLLECTION,
            points_selector=FilterSelector(filter=self._activity_filter(activity_id)),
        )

        points = []
        for section, vector in zip(sections, vectors):
            payload = {"activity_id": activity_id, "chapter_id": chapter_id, "title": title, **section}
            points.append(PointStruct(id=str(uuid.uuid4()), vector=vector, payload=payload))
        if points:
            await self.client.upsert(collection_name=self.COLLECTION, points=points)

    def _activity_filter(self, activity_id: int) -> Filter:
        return Filter(must=[FieldCondition(key="activity_id", match=MatchValue(value=activity_id))])
