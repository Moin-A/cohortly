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

  it "omits the audio group when the source has no audio" do
    text = described_class.master(Video::Renditions.for_probe(probe(audio: false)), probe(audio: false))

    expect(text).not_to include("EXT-X-MEDIA", "AUDIO=", Video::Renditions::AUDIO_CODEC)
  end
end
