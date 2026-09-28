# frozen_string_literal: true

module Video
  # Checks the published output before a video is marked ready. After this,
  # the original is deleted (lifecycle rule), so the HLS output must be
  # complete: every segment present in every rendition, durations matching the
  # source, playlists in place.
  class Verifier
    DURATION_TOLERANCE = 0.5

    def self.call(transcode, storage:) = new(transcode, storage).call

    def initialize(transcode, storage)
      @transcode = transcode
      @storage = storage
      @prefix = transcode.output_prefix
    end

    def call
      video = @transcode.video_segment_durations
      Renditions.for_probe(@transcode.probe_result).each do |rendition|
        dir = "#{@prefix}#{Playlists.stream_dir(rendition)}/"
        segments = @storage.list(dir).count { |key| key.end_with?(".ts") }
        fail!("#{rendition.name}: #{segments} segments, expected #{video.size}") unless segments == video.size
        fail!("#{rendition.name}: playlist missing") unless @storage.exist?("#{dir}#{Playlists::INDEX}")
      end
      check_duration("video", video.sum, @transcode.duration)

      if @transcode.has_audio
        check_duration("audio", @transcode.audio_segment_durations.sum, @transcode.audio_duration || @transcode.duration)
        fail!("audio: playlist missing") unless @storage.exist?("#{@prefix}#{Playlists::AUDIO_DIR}/#{Playlists::INDEX}")
      end
      fail!("master playlist missing") unless @storage.exist?(@transcode.master_key)
    end

    private

    def check_duration(label, total, expected)
      return if (total - expected).abs <= DURATION_TOLERANCE

      fail!("#{label} duration #{total.round(2)}s vs source #{expected.round(2)}s")
    end

    def fail!(message) = raise(VerificationError, message)
  end
end
