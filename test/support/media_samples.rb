# frozen_string_literal: true

require "zlib"

# Small valid media files, built by hand so the metadata in them is known.
module MediaSamples
  GPS = "GPS-48.1486N-17.1077E"

  module_function

  # A real 1x1 JPEG scan, dressed up with metadata and a trailing "video".
  JPEG = ("/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////" \
          "////////////////////////////wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAAA//EABQQAQAAAAAAAAAA" \
          "AAAAAAAAAAD/2gAIAQEAAD8AN//Z").unpack1("m").freeze

  def exif(orientation)
    entry = [ 0x0112, 3, 1, orientation, 0 ].pack("vvVvv")
    tiff = "II*\0".b + [ 8, 1 ].pack("Vv") + entry + [ 0 ].pack("V") + GPS.b
    segment(0xE1, "Exif\0\0".b + tiff)
  end

  def segment(marker, payload) = [ 0xFF, marker, payload.bytesize + 2 ].pack("CCn") + payload

  def jpeg(orientation: 1, trailer: "ftypmp42 #{GPS}")
    JPEG.byteslice(0, 2) + exif(orientation) + segment(0xE1, "http://ns.adobe.com/xap/1.0/\0#{GPS}".b) +
      segment(0xED, "Photoshop 3.0\0#{GPS}".b) + segment(0xFE, GPS.b) + JPEG.byteslice(2..) + trailer.b
  end

  def chunk(type, data) = [ data.bytesize ].pack("N") + type.b + data.b + [ Zlib.crc32(type.b + data.b) ].pack("N")

  def png(width: 3, height: 2)
    rows = ("\0".b + ("\x40\x80\xC0".b * width)) * height
    "\x89PNG\r\n\x1A\n".b + chunk("IHDR", [ width, height, 8, 2, 0, 0, 0 ].pack("NNCCCCC")) +
      chunk("tEXt", "Location\0#{GPS}") + chunk("eXIf", GPS) + chunk("IDAT", Zlib.deflate(rows)) +
      chunk("IEND", "") + GPS.b
  end

  def gif
    "GIF89a".b + [ 4, 5, 0x80, 0, 0 ].pack("vvCCC") + ("\0" * 6).b +
      "\x21\xFE".b + [ GPS.bytesize ].pack("C") + GPS.b + "\0".b +
      "\x21\xFF\x0BXMP DataXMP".b + [ GPS.bytesize ].pack("C") + GPS.b + "\0".b +
      "\x21\xFF\x0BNETSCAPE2.0\x03\x01\0\0\0".b +
      "\x2C".b + [ 0, 0, 4, 5, 0 ].pack("vvvvC") + "\x02\x02\x44\x01\0".b + "\x3B".b
  end

  def webp
    vp8x = [ 0x0C, 0, 0, 0 ].pack("C4") + [ 9, 0, 0, 19, 0, 0 ].pack("C6")
    body = "WEBP".b + riff("VP8X", vp8x) + riff("VP8L", "\x2F\x09\xC0\x04\0picture".b) + riff("EXIF", GPS) + riff("XMP ", GPS)
    "RIFF".b + [ body.bytesize ].pack("V") + body
  end

  def riff(type, data) = type.b + [ data.bytesize ].pack("V") + data.b + (data.bytesize.odd? ? "\0".b : "".b)

  def file(bytes, name: "sample")
    Tempfile.new(name).tap do |f|
      f.binmode
      f.write(bytes)
      f.flush
      f.rewind
    end
  end

  def uploaded(bytes, name:, type:)
    Rack::Test::UploadedFile.new(file(bytes).path, type, true, original_filename: name)
  end
end
