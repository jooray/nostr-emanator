# frozen_string_literal: true

module Media
  # Removes metadata (EXIF with its GPS position, XMP, IPTC, comments, camera
  # serials, embedded thumbnails) from an image without touching the picture.
  #
  # The browser and the app re-encode photos before upload, but not always: the
  # user can turn that off, GIFs are skipped, and an agent uploads the raw file.
  # A blob on a public server cannot be taken back, so this runs for every image.
  #
  # Done here in Ruby because the server has no libvips or ImageMagick, and
  # because it is lossless: containers are walked and only known-harmless parts
  # are copied. Anything after the end of the image goes too, which is where
  # phones put motion-photo videos and HDR gain maps with metadata of their own.
  class ImageCleaner
    class Damaged < StandardError; end

    Result = Struct.new(:data, :width, :height, keyword_init: true)

    PNG_KEEP = %w[
      IHDR PLTE IDAT IEND tRNS cHRM gAMA iCCP sBIT sRGB cICP bKGD hIST pHYs sPLT acTL fcTL fdAT
    ].freeze
    WEBP_KEEP = [ "VP8 ", "VP8L", "VP8X", "ALPH", "ANIM", "ANMF", "ICCP" ].freeze
    GIF_APPS = %w[NETSCAPE2.0 ANIMEXTS1.0].freeze

    # Start-of-frame markers: the segments that carry the JPEG's dimensions.
    SOF = ((0xC0..0xCF).to_a - [ 0xC4, 0xC8, 0xCC ]).freeze
    # A real marker inside entropy-coded data: not a stuffed zero, a restart
    # marker or padding.
    JPEG_MARKER = /\xFF[^\x00\xD0-\xD7\xFF]/n

    def self.clean(data, type)
      new(data).clean(type)
    end

    def initialize(data)
      @data = data.b
    end

    def clean(type)
      result =
        case type
        when "image/jpeg" then jpeg
        when "image/png" then png
        when "image/webp" then webp
        when "image/gif" then gif
        else raise ArgumentError, "unsupported image type #{type}"
        end
      damaged! unless result.width.to_i.positive? && result.height.to_i.positive?
      result
    end

    private

    attr_reader :data

    def damaged!
      raise Damaged, "truncated or malformed image"
    end

    # Bytes at `offset`, or Damaged when the file ends first.
    def slice(offset, length)
      part = data.byteslice(offset, length)
      damaged! if part.nil? || part.bytesize != length
      part
    end

    def jpeg
      out = "\xFF\xD8".b
      body = "".b
      position = 2
      orientation = 1
      width = height = nil
      scanned = false

      loop do
        # Some encoders leave out the end marker; the picture is complete anyway.
        break if scanned && position >= data.bytesize
        # Stray bytes between segments are skipped, as image viewers do.
        position = data.index("\xFF".b, position) || damaged!
        position += 1 while data.getbyte(position + 1) == 0xFF
        marker = data.getbyte(position + 1) || damaged!
        break if marker == 0xD9

        length = slice(position + 2, 2).unpack1("n")
        damaged! if length < 2
        segment = slice(position, length + 2)
        payload = segment.byteslice(4..)
        position += length + 2

        case marker
        when 0xE1
          orientation = exif_orientation(payload) || orientation
        when 0xE0
          # JFIF without its thumbnail, which can show what was cropped away.
          body << jfif(payload) if payload.start_with?("JFIF\0") && payload.bytesize >= 14
        when 0xE2
          body << segment if payload.start_with?("ICC_PROFILE\0")
        when 0xEE
          body << segment if payload.start_with?("Adobe")
        when 0xE3..0xEF, 0xFE
          next
        when 0xDA
          finish = data.index(JPEG_MARKER, position) || data.bytesize
          body << segment << data.byteslice(position, finish - position)
          position = finish
          scanned = true
        else
          height, width = payload.unpack("xnn") if SOF.include?(marker)
          body << segment
        end
      end
      damaged! unless scanned

      out << orientation_exif(orientation) if orientation != 1
      out << body << "\xFF\xD9".b
      width, height = height, width if orientation >= 5
      Result.new(data: out, width: width, height: height)
    end

    def jfif(payload)
      "\xFF\xE0".b + [ 16 ].pack("n") + payload.byteslice(0, 12) + "\0\0".b
    end

    # The one EXIF field worth keeping: without it a phone photo that was not
    # re-encoded would lie on its side.
    def exif_orientation(payload)
      return unless payload.start_with?("Exif\0\0")

      tiff = payload.byteslice(6..)
      short, long = { "II" => %w[v V], "MM" => %w[n N] }[tiff.byteslice(0, 2)]
      return unless short

      offset = tiff.byteslice(4, 4)&.unpack1(long)
      count = offset && tiff.byteslice(offset, 2)&.unpack1(short)
      return unless count

      count.times do |i|
        entry = tiff.byteslice(offset + 2 + (i * 12), 12)
        return nil unless entry&.bytesize == 12
        next unless entry.unpack1(short) == 0x0112

        value = entry.byteslice(8, 2).unpack1(short)
        return value if (1..8).cover?(value)
      end
      nil
    end

    def orientation_exif(value)
      tiff = "MM\0*".b + [ 8, 1, 0x0112, 3, 1, value, 0, 0 ].pack("NnnnNnnN")
      payload = "Exif\0\0".b + tiff
      "\xFF\xE1".b + [ payload.bytesize + 2 ].pack("n") + payload
    end

    def png
      out = slice(0, 8)
      position = 8
      width = height = nil

      loop do
        length = slice(position, 4).unpack1("N")
        type = slice(position + 4, 4)
        chunk = slice(position, length + 12)
        width, height = chunk.byteslice(8, 8).unpack("NN") if type == "IHDR"
        out << chunk if PNG_KEEP.include?(type)
        position += length + 12
        break if type == "IEND"
      end
      Result.new(data: out, width: width, height: height)
    end

    def webp
      finish = slice(4, 4).unpack1("V") + 8
      # The padding byte of the last chunk is sometimes missing.
      damaged! if finish > data.bytesize + 1
      body = "WEBP".b
      position = 12
      width = height = nil

      while position + 8 <= finish
        type = slice(position, 4)
        length = slice(position + 4, 4).unpack1("V")
        payload = slice(position + 8, length)
        position += 8 + length + (length % 2)
        next unless WEBP_KEEP.include?(type)

        size = webp_size(type, payload)
        width, height = size if size && width.nil?
        # Bits 3 and 2 of the flags announce EXIF and XMP chunks.
        payload.setbyte(0, payload.getbyte(0) & ~0x0C) if type == "VP8X"
        body << type << [ length ].pack("V") << payload
        body << "\0" if length.odd?
      end
      damaged! unless body.match?(/VP8 |VP8L|ANMF/n)
      Result.new(data: "RIFF".b + [ body.bytesize ].pack("V") + body, width: width, height: height)
    end

    def webp_size(type, payload)
      case type
      when "VP8X"
        damaged! if payload.bytesize < 10
        [ uint24(payload, 4) + 1, uint24(payload, 7) + 1 ]
      when "VP8 "
        damaged! if payload.bytesize < 10
        payload.byteslice(6, 4).unpack("vv").map { |n| n & 0x3FFF }
      when "VP8L"
        damaged! if payload.bytesize < 5
        bits = payload.byteslice(1, 4).unpack1("V")
        [ (bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1 ]
      end
    end

    def uint24(bytes, offset)
      bytes.getbyte(offset) | (bytes.getbyte(offset + 1) << 8) | (bytes.getbyte(offset + 2) << 16)
    end

    def gif
      header = slice(0, 13)
      width, height, flags = header.byteslice(6, 5).unpack("vvC")
      table = flags.anybits?(0x80) ? 3 * (2 << (flags & 7)) : 0
      out = header + slice(13, table)
      position = 13 + table
      pictures = 0

      loop do
        case data.getbyte(position)
        when 0x3B
          break
        when nil
          # Some encoders leave out the end marker.
          pictures.positive? ? break : damaged!
        when 0x21
          label = slice(position + 1, 1).getbyte(0)
          finish = skip_sub_blocks(position + 2)
          block = slice(position, finish - position)
          keep = label == 0xF9 || (label == 0xFF && GIF_APPS.include?(block.byteslice(3, 11)))
          out << block if keep
          position = finish
        when 0x2C
          local = slice(position, 10).getbyte(9)
          colours = local.anybits?(0x80) ? 3 * (2 << (local & 7)) : 0
          finish = skip_sub_blocks(position + 10 + colours + 1)
          out << slice(position, finish - position)
          pictures += 1
          position = finish
        else
          damaged!
        end
      end
      Result.new(data: out << "\x3B".b, width: width, height: height)
    end

    def skip_sub_blocks(position)
      while (length = data.getbyte(position) || damaged!).positive?
        position += length + 1
      end
      position + 1
    end
  end
end
