# frozen_string_literal: true

require "open3"

module Video
  # Words → caption lines → WebVTT, plus the one-file subtitles playlist that
  # HLS needs. Both live under subs/ in the transcode's output folder.
  module Captions
    DIR = "subs"
    FILE = "captions.vtt"
    MAX_GAP_SECONDS = 0.7 # a longer pause starts a new caption
    MAX_CUE_CHARS = 42
    MAX_CUE_SECONDS = 6.0
    MIN_CUE_SECONDS = 0.8 # very short captions stay up long enough to read

    module_function

    def cues(words)
      words.reject { |word| word.text.to_s.empty? }.sort_by(&:start).each_with_object([]) do |word, built|
        cue = built.last
        if cue.nil? || new_cue?(cue, word)
          built << { start: word.start, stop: word.stop, text: word.text.dup }
        else
          cue[:stop] = word.stop
          cue[:text] << " " << word.text
        end
      end
    end

    # first_pts: the MPEG-TS timestamp of time zero in the video's segments.
    # Without it players would show captions ~1.4 s early.
    def vtt(cues, first_pts)
      entries = cues.each_with_index.map do |cue, index|
        following = cues[index + 1]
        stop = [ cue[:stop], cue[:start] + MIN_CUE_SECONDS ].max
        stop = [ stop, following[:start] ].min if following
        "#{timestamp(cue[:start])} --> #{timestamp(stop)}\n#{cue[:text]}\n"
      end
      "WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:#{first_pts},LOCAL:00:00:00.000\n\n#{entries.join("\n")}"
    end

    def playlist(duration)
      <<~M3U
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:#{duration.ceil}
        #EXT-X-MEDIA-SEQUENCE:0
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXTINF:#{format('%.3f', duration)},
        #{FILE}
        #EXT-X-ENDLIST
      M3U
    end

    # The first packet's timestamp in one of our .ts audio segments.
    def first_pts(segment_path)
      out, _status = Open3.capture2("ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "packet=pts",
                                    "-read_intervals", "%+#1", "-of", "csv=p=0", segment_path.to_s)
      value = out.lines.first.to_s.strip.delete(",")
      raise TranscodeError, "could not read the audio's first timestamp" if value.empty?

      value.to_i
    end

    def new_cue?(cue, word)
      word.start - cue[:stop] > MAX_GAP_SECONDS ||
        word.stop - cue[:start] > MAX_CUE_SECONDS ||
        (cue[:text].size + 1 + word.text.size > MAX_CUE_CHARS && cue[:text].match?(/[.?!,]\z/))
    end

    def timestamp(seconds)
      ms = (seconds * 1000).round
      format("%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    end
  end
end
