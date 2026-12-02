# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Playlists do
  def probe(audio: true) = Video::Probe::Result.new(duration: 20.0, width: 1920, height: 1080, audio:, format_name: "mov")

  let(:full) { Video::SEGMENT_SECONDS.to_f }

  it "parses segment durations" do
    text = "#EXTM3U\n#EXTINF:6.000000,\nseg_00002.ts\n#EXTINF:2.5,\nseg_00003.ts\n#EXT-X-ENDLIST\n"

    expect(described_class.durations(text)).to eq([ 6.0, 2.5 ])
  end

  it "builds a VOD media playlist numbered from zero" do
    text = described_class.media([ full, full, 2.5 ])

    expect(text).to start_with("#EXTM3U\n")
    expect(text).to include("#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-TARGETDURATION:#{full.ceil}", "#EXT-X-ENDLIST")
    expect(text.scan(/^seg_\d+\.ts$/)).to eq([ Video.segment_name(0), Video.segment_name(1), Video.segment_name(2) ])
    expect(described_class.durations(text)).to eq([ full, full, 2.5 ])
  end

  it "builds a master playlist with an audio group" do
    renditions = Video::Renditions.for_probe(probe)
    text = described_class.master(renditions, probe)

    expect(text).to include(%(#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="#{described_class::AUDIO_GROUP}"))
    expect(text).to include(%(URI="#{described_class::AUDIO_DIR}/#{described_class::INDEX}"))
    expect(text).to include("RESOLUTION=1920x1080", "RESOLUTION=1280x720", %(AUDIO="#{described_class::AUDIO_GROUP}"))
    expect(text).to include("stream_1080p/index.m3u8", "stream_720p/index.m3u8")
    expect(text).to include(%(CODECS="avc1.640028,#{Video::Renditions::AUDIO_CODEC}"))
    expect(text).to include("BANDWIDTH=#{renditions.first.bitrate_bps + Video::Renditions::AUDIO_BITRATE_BPS}")
  end

  it "lists a captions track and points every rendition at it" do
    renditions = Video::Renditions.for_probe(probe)
    text = described_class.master(renditions, probe, subtitles: "en-US")

    subtitles_line = text.lines.find { |line| line.include?("TYPE=SUBTITLES") }
    expect(subtitles_line).to include(%(GROUP-ID="#{described_class::SUBTITLES_GROUP}"))
    expect(subtitles_line).to include(%(LANGUAGE="en-US"), %(URI="#{Video::Captions::DIR}/#{described_class::INDEX}"))
    # DEFAULT=NO would mean Safari never turns the track on by itself; the
    # viewer would have to find the captions menu and pick it, which is easy to miss.
    expect(subtitles_line).to include("DEFAULT=YES,AUTOSELECT=YES")
    expect(text.scan(%(SUBTITLES="#{described_class::SUBTITLES_GROUP}")).size).to eq(renditions.size)
  end

  it "leaves captions out unless asked" do
    expect(described_class.master(Video::Renditions.for_probe(probe), probe)).not_to include("SUBTITLES")
  end

  it "omits the audio group when the source has no audio" do
    text = described_class.master(Video::Renditions.for_probe(probe(audio: false)), probe(audio: false))

    expect(text).not_to include("EXT-X-MEDIA", "AUDIO=", Video::Renditions::AUDIO_CODEC)
  end
end
