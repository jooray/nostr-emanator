# frozen_string_literal: true

require_relative "../../test_helper"

class ImageCleanerTest < ActiveSupport::TestCase
  GPS = MediaSamples::GPS

  def clean(bytes, type) = Media::ImageCleaner.clean(bytes, type)

  test "every format loses its metadata and keeps its size" do
    { "image/jpeg" => [ MediaSamples.jpeg, 1, 1 ], "image/png" => [ MediaSamples.png, 3, 2 ],
      "image/gif" => [ MediaSamples.gif, 4, 5 ], "image/webp" => [ MediaSamples.webp, 10, 20 ] }.each do |type, (bytes, width, height)|
      assert_includes bytes, GPS, "#{type} sample must contain the location to begin with"
      result = clean(bytes, type)
      refute_includes result.data, GPS, type
      assert_equal [ width, height ], [ result.width, result.height ], type
      assert_equal type, Media::Sniffer.detect(result.data)
      assert_equal result.data, clean(result.data, type).data, "#{type}: cleaning twice changes nothing"
    end
  end

  test "a JPEG keeps its rotation and nothing else from EXIF" do
    result = clean(MediaSamples.jpeg(orientation: 6), "image/jpeg")
    refute_includes result.data, GPS
    assert_equal 6, Media::ImageCleaner.new("x").send(:exif_orientation, result.data.byteslice(6, 32))
    assert_equal MediaSamples::JPEG.bytesize + 36, result.data.bytesize
  end

  test "a clean JPEG comes out byte for byte the same" do
    assert_equal MediaSamples::JPEG, clean(MediaSamples::JPEG, "image/jpeg").data
  end

  test "an animated GIF keeps looping" do
    assert_includes clean(MediaSamples.gif, "image/gif").data, "NETSCAPE2.0"
  end

  test "WebP flags no longer promise EXIF and XMP" do
    data = clean(MediaSamples.webp, "image/webp").data
    assert_equal 0, data.getbyte(data.index("VP8X") + 8) & 0x0C
    assert_equal data.bytesize - 8, data.byteslice(4, 4).unpack1("V")
  end

  test "small faults that viewers forgive are forgiven" do
    gif = MediaSamples.gif
    end_at = clean(gif, "image/gif").data
    assert_equal end_at, clean(end_at.byteslice(0...-1), "image/gif").data, "GIF without its end marker"

    jpeg = MediaSamples::JPEG
    second = 4 + jpeg.byteslice(4, 2).unpack1("n")
    stray = jpeg.byteslice(0, second) + "\x00\x01".b + jpeg.byteslice(second..)
    assert_equal jpeg, clean(stray, "image/jpeg").data, "stray bytes between JPEG segments"
  end

  test "damaged files are refused, never passed through" do
    { "image/jpeg" => MediaSamples.jpeg, "image/png" => MediaSamples.png,
      "image/gif" => MediaSamples.gif, "image/webp" => MediaSamples.webp }.each do |type, bytes|
      (1..60).each do |length|
        assert_raises(Media::ImageCleaner::Damaged, "#{type} cut to #{length}") { clean(bytes.byteslice(0, length), type) }
      end
    end
  end
end
