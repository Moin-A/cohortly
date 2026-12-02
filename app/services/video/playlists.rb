# frozen_string_literal: true

module Video
  # Builds the final HLS playlists from the segment durations each slice
  # recorded. Slices number their segments globally, so the media playlist is
  # simply seg_00000.ts … in order.
  module Playlists
    MASTER = "master.m3u8"
    INDEX = "index.m3u8"
    AUDIO_GROUP = "aud"
    AUDIO_DIR = "audio"
    SUBTITLES_GROUP = "subs"

    module_function

    def durations(text)
      text.scan(/^#EXTINF:([\d.]+),/).flatten.map(&:to_f)
    end

    def media(durations)
      lines = [
        "#EXTM3U", "#EXT-X-VERSION:3",
        "#EXT-X-TARGETDURATION:#{durations.max.to_f.ceil}",
        "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-PLAYLIST-TYPE:VOD"
      ]
      durations.each_with_index do |duration, index|
        lines << format("#EXTINF:%.6f,", duration) << Video.segment_name(index)
      end
      lines << "#EXT-X-ENDLIST"
      lines.join("\n") + "\n"
    end

    def stream_dir(rendition) = "stream_#{rendition.name}"

    # subtitles: the captions' language code (e.g. "en-US") when the transcode has captions, else nil.
    def master(renditions, probe, subtitles: nil)
      lines = [ "#EXTM3U", "#EXT-X-VERSION:3" ]
      if probe.audio?
        lines << %(#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="#{AUDIO_GROUP}",NAME="default",DEFAULT=YES,) +
                 %(AUTOSELECT=YES,URI="#{AUDIO_DIR}/#{INDEX}")
      end
      if subtitles
        lines << %(#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="#{SUBTITLES_GROUP}",NAME="Captions",LANGUAGE="#{subtitles}",) +
                 %(DEFAULT=YES,AUTOSELECT=YES,URI="#{Captions::DIR}/#{INDEX}")
      end
      renditions.each do |rendition|
        bandwidth = rendition.bitrate_bps + (probe.audio? ? Renditions::AUDIO_BITRATE_BPS : 0)
        codecs = [ Renditions.codecs(rendition), (Renditions::AUDIO_CODEC if probe.audio?) ].compact.join(",")
        attributes = [ "BANDWIDTH=#{bandwidth}", "RESOLUTION=#{Renditions.resolution(rendition, probe)}", %(CODECS="#{codecs}") ]
        attributes << %(AUDIO="#{AUDIO_GROUP}") if probe.audio?
        attributes << %(SUBTITLES="#{SUBTITLES_GROUP}") if subtitles
        lines << "#EXT-X-STREAM-INF:#{attributes.join(",")}" << "#{stream_dir(rendition)}/#{INDEX}"
      end
      lines.join("\n") + "\n"
    end
  end
end
