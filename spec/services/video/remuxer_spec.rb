# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Remuxer do
  it "turns a streamed WebM (no duration) into a seekable MKV with a duration" do
    Dir.mktmpdir do |dir|
      output = File.join(dir, described_class::MEZZANINE_NAME)
      described_class.call(VideoClips.path(:webm_streamed), output)
      result = Video::Probe.call(output)

      expect(result.duration).to be_within(0.2).of(VideoClips::SECONDS)
      expect(result).to be_audio
      expect([ result.width, result.height ]).to eq(VideoClips::SIZES[:webm_streamed].values_at(:width, :height))
    end
  end

  it "keeps a file without audio" do
    Dir.mktmpdir do |dir|
      output = File.join(dir, described_class::MEZZANINE_NAME)
      described_class.call(VideoClips.path(:no_audio), output)

      expect(Video::Probe.call(output)).not_to be_audio
    end
  end
end
