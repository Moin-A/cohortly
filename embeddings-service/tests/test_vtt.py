from app.vtt import Cue, parse_vtt

SAMPLE = """WEBVTT
X-TIMESTAMP-MAP=MPEGTS:133500,LOCAL:00:00:00.000

00:00:01.000 --> 00:00:02.000
Hello there.

00:00:02.500 --> 00:00:04.000
This is <i>cue two</i> &amp; more.
"""


def test_parses_cues_in_order_with_sequence_index():
    cues = parse_vtt(SAMPLE)

    assert cues == [
        Cue(sequence_index=0, text="Hello there.", start=1.0, end=2.0),
        Cue(sequence_index=1, text="This is cue two & more.", start=2.5, end=4.0),
    ]


def test_a_single_cue_video_parses_to_one_cue():
    single = "WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nOnly this.\n"

    cues = parse_vtt(single)

    assert cues == [Cue(sequence_index=0, text="Only this.", start=0.0, end=1.0)]
