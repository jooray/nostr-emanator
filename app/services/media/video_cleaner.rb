# frozen_string_literal: true

require "json"

module Media
  # Rewrites a video's container without its metadata: location, camera model,
  # dates, chapters, data tracks (action cameras store a GPS trace in one) and
  # cover art. The picture and sound are copied, not re-encoded, so this takes
  # seconds and loses nothing.
  #
  # Needs ffmpeg. An install without it still uploads, but the caller is told
  # the metadata is still there and passes that on to the user.
  class VideoCleaner
    class Damaged < StandardError; end

    Result = Struct.new(:type, :width, :height, keyword_init: true)

    TIMEOUT = 120
    # QuickTime becomes MP4 when its codecs allow it, because more clients play
    # it. The other way round is for old phone recordings (H.263, AMR sound).
    FORMATS = {
      "video/mp4" => [ [ "mp4", "video/mp4" ], [ "mov", "video/quicktime" ] ],
      "video/quicktime" => [ [ "mp4", "video/mp4" ], [ "mov", "video/quicktime" ] ],
      "video/webm" => [ [ "webm", "video/webm" ] ],
      # Phone voice memos carry the place they were recorded at.
      "audio/mp4" => [ [ "ipod", "audio/mp4" ] ]
    }.freeze

    def self.ffmpeg = executable("ffmpeg")
    def self.ffprobe = executable("ffprobe")
    def self.available? = ffmpeg.present? && ffprobe.present?

    def self.executable(name)
      ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).map { |dir| File.join(dir, name) }
         .find { |path| File.file?(path) && File.executable?(path) }
    end

    def initialize(source, destination, type)
      @source = source
      @destination = destination
      @type = type
    end

    def clean!
      written = FORMATS.fetch(@type).find { |muxer, _| remux(muxer) }
      raise Damaged, "ffmpeg could not read the video" unless written

      probe(written.last)
    end

    private

    # Naming the demuxer matters: ffmpeg must not be talked into treating the
    # upload as a playlist that names other files or addresses.
    def demuxer = @type == "video/webm" ? "matroska" : "mov"

    def remux(muxer)
      _, ok = Command.run(
        self.class.ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
        "-protocol_whitelist", "file", "-f", demuxer, "-i", "file:#{@source}",
        "-map", "0:V?", "-map", "0:a?", "-c", "copy",
        "-map_metadata", "-1", "-map_metadata:s", "-1", "-map_chapters", "-1",
        "-fflags", "+bitexact", *(muxer == "webm" ? [] : [ "-movflags", "+faststart" ]),
        "-f", muxer, "file:#{@destination}",
        timeout: TIMEOUT
      )
      ok && File.size?(@destination).present?
    end

    def probe(type)
      json, ok = Command.run(
        self.class.ffprobe, "-v", "error", "-protocol_whitelist", "file",
        "-show_entries", "stream=codec_type,width,height:stream_side_data=rotation",
        "-of", "json", "file:#{@destination}", timeout: 30
      )
      raise Damaged, "ffprobe could not read the video" unless ok

      streams = JSON.parse(json)["streams"].to_a
      raise Damaged, "no playable tracks" if streams.empty?

      video = streams.find { |s| s["codec_type"] == "video" }
      # A sound recording in a video container.
      return Result.new(type: type == "video/webm" ? "audio/webm" : "audio/mp4") unless video

      width, height = video.values_at("width", "height")
      rotation = video["side_data_list"].to_a.filter_map { |d| d["rotation"] }.first.to_i
      width, height = height, width if (rotation % 180).abs == 90
      Result.new(type: type, width: width, height: height)
    rescue JSON::ParserError
      raise Damaged, "ffprobe answered nonsense"
    end
  end
end
