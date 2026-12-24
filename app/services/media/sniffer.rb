# frozen_string_literal: true

module Media
  # Decides what a file is from its bytes. The name and the declared content
  # type come from outside and are never consulted: an HTML page called
  # photo.jpg must not end up on a media server under our signature.
  module Sniffer
    HEAD_BYTES = 4096

    IMAGES = %w[image/jpeg image/png image/gif image/webp].freeze

    # MIME type → the extension Nostr clients expect at the end of the URL.
    EXTENSIONS = {
      "image/jpeg" => "jpg", "image/png" => "png", "image/gif" => "gif", "image/webp" => "webp",
      "video/mp4" => "mp4", "video/quicktime" => "mov", "video/webm" => "webm",
      "audio/mpeg" => "mp3", "audio/mp4" => "m4a", "audio/ogg" => "ogg", "audio/flac" => "flac",
      "audio/wav" => "wav", "audio/aac" => "aac", "audio/webm" => "weba",
      "application/pdf" => "pdf"
    }.freeze

    # Recognised, but refused: their metadata cannot be removed here and hardly
    # any Nostr client shows them.
    HEIF = "image/heif"

    HEIF_BRANDS = %w[heic heix heim heis hevc hevx mif1 msf1 avif avis].freeze
    MP4_BRAND = /\A(iso|mp4|avc|M4V|dash|MSNV|3g|XAVC|f4v|F4V|cmf)/
    # QuickTime files from before `ftyp` existed start with one of these.
    BARE_QUICKTIME = %w[moov mdat wide free skip pnot].freeze

    module_function

    # Returns a MIME type or nil.
    def type_of(path)
      detect(File.binread(path, HEAD_BYTES).to_s)
    end

    def detect(head)
      head = head.b
      return "image/jpeg" if head.start_with?("\xFF\xD8\xFF".b)
      return "image/png" if head.start_with?("\x89PNG\r\n\x1A\n".b)
      return "image/gif" if head.start_with?("GIF87a", "GIF89a")
      return "application/pdf" if head.start_with?("%PDF-")
      return "audio/ogg" if head.start_with?("OggS")
      return "audio/flac" if head.start_with?("fLaC")
      return riff(head) if head.start_with?("RIFF")
      return iso_media(head) if head.byteslice(4, 4) == "ftyp"
      return "video/quicktime" if BARE_QUICKTIME.include?(head.byteslice(4, 4))
      # Matroska's DocType sits in the first few dozen bytes; only WebM plays in
      # clients, so plain .mkv is refused.
      return ("video/webm" if head.byteslice(0, 128).include?("webm")) if head.start_with?("\x1A\x45\xDF\xA3".b)

      mpeg_audio(head)
    end

    def riff(head)
      case head.byteslice(8, 4)
      when "WEBP" then "image/webp"
      when "WAVE" then "audio/wav"
      end
    end

    def iso_media(head)
      brand = head.byteslice(8, 4).to_s
      return HEIF if HEIF_BRANDS.include?(brand)
      return "audio/mp4" if brand.match?(/\AM4[AB]/)
      return "video/quicktime" if brand == "qt  "

      "video/mp4" if brand.match?(MP4_BRAND)
    end

    def mpeg_audio(head)
      return "audio/mpeg" if head.start_with?("ID3")

      first, second = head.bytes.first(2)
      return unless first == 0xFF && second
      return "audio/aac" if [ 0xF0, 0xF1, 0xF8, 0xF9 ].include?(second)

      "audio/mpeg" if [ 0xE2, 0xE3, 0xF2, 0xF3, 0xFA, 0xFB ].include?(second)
    end
  end
end
