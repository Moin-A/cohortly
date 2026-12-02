import re
from dataclasses import dataclass

# WEBVTT allows inline markup tags (<i>, <b>, <c>, timestamps) and HTML
# entities inside cue text; both are stripped before embedding, since the
# tags carry no semantic meaning and would otherwise pollute the vector.
_TAG_RE = re.compile(r"<[^>]+>")
_TIMESTAMP_LINE_RE = re.compile(r"^(\d{2}:\d{2}:\d{2}\.\d{3}) --> (\d{2}:\d{2}:\d{2}\.\d{3})")
_ENTITIES = {"&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": '"', "&apos;": "'"}


@dataclass
class Cue:
    sequence_index: int
    text: str
    start: float
    end: float


def parse_vtt(text: str) -> list[Cue]:
    blocks = re.split(r"\n{2,}", text.strip())
    cues: list[Cue] = []

    for block in blocks:
        lines = block.splitlines()
        timestamp_line = next((line for line in lines if _TIMESTAMP_LINE_RE.match(line)), None)
        if timestamp_line is None:
            continue  # the WEBVTT header, X-TIMESTAMP-MAP line, etc.

        match = _TIMESTAMP_LINE_RE.match(timestamp_line)
        start, end = _parse_timestamp(match.group(1)), _parse_timestamp(match.group(2))
        body = " ".join(lines[lines.index(timestamp_line) + 1:])
        cues.append(Cue(sequence_index=len(cues), text=_clean(body), start=start, end=end))

    return cues


def _clean(text: str) -> str:
    text = _TAG_RE.sub("", text)
    for entity, replacement in _ENTITIES.items():
        text = text.replace(entity, replacement)
    return text.strip()


def _parse_timestamp(value: str) -> float:
    hours, minutes, rest = value.split(":")
    seconds, millis = rest.split(".")
    return int(hours) * 3600 + int(minutes) * 60 + int(seconds) + int(millis) / 1000
