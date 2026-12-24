# frozen_string_literal: true

require_relative "../../test_helper"

class VideoCleanerTest < ActiveSupport::TestCase
  setup do
    skip "ffmpeg is not installed" unless Media::VideoCleaner.available?
    @dir = Dir.mktmpdir
  end

  teardown { FileUtils.rm_rf(@dir) if @dir }

  def sample(name, *options)
    path = File.join(@dir, name)
    system(Media::VideoCleaner.ffmpeg, "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=size=64x32:rate=5:duration=1",
           "-metadata", "location=+48.1486+017.1077/", "-metadata", "comment=SECRETPLACE", *("-movflags" if name.end_with?("mp4")), *("use_metadata_tags" if name.end_with?("mp4")), *options, path, exception: true)
    path
  end

  test "location and comments are gone, the picture is not re-encoded" do
    path = sample("a.mp4", "-c:v", "mpeg4")
    assert_includes File.binread(path), "+48.1486"

    result = Media::Preparer.new(path).call

    bytes = File.binread(path)
    refute_includes bytes, "+48.1486"
    refute_includes bytes, "SECRETPLACE"
    assert_equal [ "video/mp4", 64, 32, true ], [ result.type, result.width, result.height, result.metadata_removed ]
    assert_equal [ "a.mp4" ], Dir.children(@dir), "no half-written copy may stay behind"
    assert_equal Digest::SHA256.hexdigest(bytes), result.sha256
  end

  test "a QuickTime file becomes MP4 so more clients play it" do
    path = sample("a.mov", "-c:v", "mpeg4")
    assert_equal "video/quicktime", Media::Sniffer.type_of(path)
    assert_equal "video/mp4", Media::Preparer.new(path).call.type
    assert_equal "video/mp4", Media::Sniffer.type_of(path)
  end

  test "a phone recording whose codec MP4 cannot hold goes into QuickTime" do
    path = sample("a.3gp", "-c:v", "h263", "-s", "128x96")
    assert_equal "video/mp4", Media::Sniffer.type_of(path)
    result = Media::Preparer.new(path).call
    assert_equal [ "video/quicktime", 128, 96, true ], [ result.type, result.width, result.height, result.metadata_removed ]
    refute_includes File.binread(path), "SECRETPLACE"
  end

  test "a voice memo loses its metadata too" do
    path = File.join(@dir, "memo.m4a")
    system(Media::VideoCleaner.ffmpeg, "-loglevel", "error", "-f", "lavfi", "-i", "sine=duration=1", "-c:a", "aac",
           "-metadata", "title=SECRETPLACE", path, exception: true)
    assert_includes File.binread(path), "SECRETPLACE"
    result = Media::Preparer.new(path).call
    assert_equal [ "audio/mp4", nil, true ], [ result.type, result.width, result.metadata_removed ]
    refute_includes File.binread(path), "SECRETPLACE"
  end

  test "a file that only starts like a video is refused" do
    path = File.join(@dir, "x.mp4")
    File.binwrite(path, "\0\0\0\x18ftypisom" + ("junk" * 100))
    assert_raises(Media::Preparer::Rejected) { Media::Preparer.new(path).call }
  end

  test "without ffmpeg the file passes and says its metadata is still there" do
    path = sample("a.mp4", "-c:v", "mpeg4")
    before = File.binread(path)
    Media::VideoCleaner.stub_available(false) do
      refute Media::Preparer.new(path).call.metadata_removed
    end
    assert_equal before, File.binread(path)
  end

  test "a program that hangs is killed" do
    started = Time.now
    _, ok = Media::Command.run("/bin/sleep", "30", timeout: 1)
    refute ok
    assert_operator Time.now - started, :<, 5
  end
end

class Media::VideoCleaner
  def self.stub_available(value)
    original = method(:available?)
    define_singleton_method(:available?) { value }
    yield
  ensure
    define_singleton_method(:available?, original)
  end
end
