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
    PIECE = /^[^#\s].*$/ # a line naming a file, not a tag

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

    # A stored playlist, ready for a browser. Storage is private, so each piece
    # it names becomes a signed link. The master names only other playlists,
    # which the browser asks Rails for, so it stays as it is.
    def for_browser(key, storage: Storage.default)
      text = storage.read(key)
      return text if File.basename(key) == MASTER

      pieces = text.scan(PIECE).map { |name| File.join(File.dirname(key), name) }
      links = storage.urls_for(pieces, expires_in: Globals::RECORDING_PIECE_URL_TTL)
      text.gsub(PIECE) { links.shift }
    end
  end
end
