# frozen_string_literal: true

require_relative "../../test_helper"

class SnifferTest < ActiveSupport::TestCase
  def detect(bytes) = Media::Sniffer.detect(bytes.b)

  test "knows media by its bytes" do
    {
      "\0\0\0\x18ftypisom" => "video/mp4", "\0\0\0\x14ftypqt  " => "video/quicktime",
      "\0\0\0\x18ftypM4A " => "audio/mp4", "\0\0\0\x18ftypheic" => Media::Sniffer::HEIF,
      "\0\0\0\x18ftypavif" => Media::Sniffer::HEIF, "\0\0\x10\0moov" => "video/quicktime",
      "\x1A\x45\xDF\xA3\x9F\x42\x82\x84webm" => "video/webm", "ID3\x04" => "audio/mpeg",
      "OggS\0" => "audio/ogg", "RIFF\0\0\0\0WAVE" => "audio/wav", "%PDF-1.7" => "application/pdf"
    }.each { |bytes, type| assert_equal type, detect(bytes), bytes.inspect }
  end

  test "refuses documents that run scripts, and everything unknown" do
    [ "<svg xmlns='http://www.w3.org/2000/svg'>", "<!DOCTYPE html>", "<?xml version='1.0'?><svg/>", "PK\x03\x04",
      "#!/bin/sh", "#EXTM3U\n", "\x1A\x45\xDF\xA3\x9F\x42\x82\x88matroska", "", "\0" ].each do |bytes|
      assert_nil detect(bytes), bytes.inspect
    end
  end
end
