# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Captions do
  def word(text, start, stop) = Video::Transcriber::Word.new(text:, start:, stop:)

  let(:pause) { described_class::MAX_GAP_SECONDS + 0.1 }

  describe ".cues" do
    it "keeps words that follow each other in one cue" do
      cues = described_class.cues([ word("Look,", 1.0, 1.4), word("Celia.", 1.5, 2.0) ])

      expect(cues).to eq([ { start: 1.0, stop: 2.0, text: "Look, Celia." } ])
    end

    it "starts a new cue after a pause" do
      cues = described_class.cues([ word("One.", 1.0, 1.5), word("Two.", 1.5 + pause, 3.0) ])

      expect(cues.map { _1[:text] }).to eq([ "One.", "Two." ])
    end

    it "splits a cue that would run longer than MAX_CUE_SECONDS, without losing words" do
      run = (0...12).map { |i| word("w#{i}", i * 0.7, i * 0.7 + 0.6) }
      cues = described_class.cues(run)

      expect(cues.size).to be > 1
      expect(cues).to all(satisfy { |cue| cue[:stop] - cue[:start] <= described_class::MAX_CUE_SECONDS })
      expect(cues.map { _1[:text] }.join(" ")).to eq(run.map(&:text).join(" "))
    end

    it "breaks a long line at punctuation once past MAX_CUE_CHARS" do
      long = "w" * (described_class::MAX_CUE_CHARS - 2)
      cues = described_class.cues([ word("#{long}.", 0.0, 0.3), word("Next", 0.4, 0.6) ])

      expect(cues.map { _1[:text] }).to eq([ "#{long}.", "Next" ])
    end

    it "sorts words by start time and ignores empty ones" do
      cues = described_class.cues([ word("b", 1.5, 2.2), word("", 1.3, 1.4), word("a", 1.0, 1.2) ])

      expect(cues).to eq([ { start: 1.0, stop: 2.2, text: "a b" } ])
    end

    it "returns nothing for no words" do
      expect(described_class.cues([])).to eq([])
    end
  end

  describe ".vtt" do
    let(:pts) { 126_000 }

    it "starts with the header that ties caption time zero to the video's MPEG-TS clock" do
      text = described_class.vtt([ { start: 1.0, stop: 2.0, text: "Hi." } ], pts)

      expect(text).to start_with("WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:#{pts},LOCAL:00:00:00.000\n\n")
    end

    it "writes hh:mm:ss.mmm times and the caption text" do
      text = described_class.vtt([ { start: 3665.3, stop: 3667.0, text: "Look, Celia." } ], pts)

      expect(text).to include("01:01:05.300 --> 01:01:07.000\nLook, Celia.\n")
    end

    it "gives very short cues at least MIN_CUE_SECONDS, but never overlaps the next cue" do
      cues = [ { start: 1.0, stop: 1.1, text: "A" }, { start: 1.3, stop: 1.4, text: "B" }, { start: 5.0, stop: 5.1, text: "C" } ]
      text = described_class.vtt(cues, pts)

      expect(text).to include("00:00:01.000 --> 00:00:01.300\nA")
      expect(text).to include("00:00:05.000 --> #{format('00:00:%06.3f', 5 + described_class::MIN_CUE_SECONDS)}\nC")
    end
  end

  describe ".playlist" do
    it "is a one-file VOD subtitles playlist as long as the video" do
      text = described_class.playlist(12.5)

      expect(text).to include("#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-TARGETDURATION:13", "#EXTINF:12.500,", "#EXT-X-ENDLIST")
      expect(text.lines.map(&:chomp)).to include(described_class::FILE)
    end
  end
end
