# frozen_string_literal: true

require "rails_helper"
require "vips"

RSpec.describe Video::Probe do
  it "reads duration, display size, audio presence and container" do
    result = described_class.call(VideoClips.path(:hd))

    expect(result.duration).to be_within(0.1).of(VideoClips::SECONDS)
    expect([ result.width, result.height ]).to eq(VideoClips::SIZES[:hd].values_at(:width, :height))
    expect(result).to be_audio
    expect(result).to be_landscape
    expect(result).not_to be_remux_needed
  end

  it "reports display size for a rotated (portrait) video" do
    result = described_class.call(VideoClips.path(:portrait))

    expect([ result.width, result.height ]).to eq(VideoClips::SIZES[:portrait].values_at(:width, :height))
    expect(result).not_to be_landscape
  end

  it "reports the video stream's length as the duration, and the audio's separately" do
    result = described_class.call(VideoClips.path(:long_audio))

    expect(result.duration).to be_within(0.1).of(VideoClips::LONG_AUDIO_VIDEO_SECONDS)
    expect(result.audio_duration).to be_within(0.1).of(VideoClips::LONG_AUDIO_AUDIO_SECONDS)
  end

  it "reads stream lengths from a remuxed MKV too" do
    Dir.mktmpdir do |dir|
      mkv = File.join(dir, Video::Remuxer::MEZZANINE_NAME)
      Video::Remuxer.call(VideoClips.path(:long_audio), mkv)
      result = described_class.call(mkv)

      expect(result.duration).to be_within(0.1).of(VideoClips::LONG_AUDIO_VIDEO_SECONDS)
      expect(result.audio_duration).to be_within(0.1).of(VideoClips::LONG_AUDIO_AUDIO_SECONDS)
    end
  end

  it "reports no audio when there is none" do
    expect(described_class.call(VideoClips.path(:no_audio))).not_to be_audio
  end

  it "flags a streamed WebM for remuxing, and tolerates its missing duration when asked" do
    result = described_class.call(VideoClips.path(:webm_streamed), require_duration: false)

    expect(result).to be_remux_needed
    expect { described_class.call(VideoClips.path(:webm_streamed)) }
      .to raise_error(Video::InvalidInput, /duration/)
  end

  it "probes over HTTP", :video_storage do
    key = "spec/#{SecureRandom.hex(4)}/hd.mp4"
    video_storage.upload_file(key, VideoClips.path(:hd), content_type: "video/mp4")

    expect(described_class.call(video_storage.url_for(key)).duration).to be_within(0.1).of(VideoClips::SECONDS)
  end

  it "raises InvalidInput for unreadable, missing, audio-only and still-image input" do
    png = Rails.root.join("tmp/test_clips/still.png")
    Vips::Image.black(8, 8).pngsave(png.to_s)

    expect { described_class.call(VideoClips.path(:not_video)) }.to raise_error(Video::InvalidInput)
    expect { described_class.call(Rails.root.join("tmp/nope.mp4")) }.to raise_error(Video::InvalidInput)
    expect { described_class.call(VideoClips.path(:audio_only)) }.to raise_error(Video::InvalidInput, /no video/)
    expect { described_class.call(png) }.to raise_error(Video::InvalidInput)
  end
end
