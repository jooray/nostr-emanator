# frozen_string_literal: true

require_relative "job_test_helper"
require "fileutils"

# C6/H10: the upload runs in a background job, so one file failing must not
# take the others down with it, and every outcome has to land on the row the
# browser is polling.
class BlossomUploadJobTest < ActiveSupport::TestCase
  include JobTestHelper

  def teardown
    FileUtils.rm_rf(BlossomUpload.staging_dir)
  end

  def test_successful_upload_completes_and_removes_the_staged_file
    upload = staged_upload
    path = upload.file_path

    with_uploader(->(_media) { "https://blossom.example/abc.png" }) do
      BlossomUploadJob.perform_now(upload.id)
    end

    upload.reload
    assert_equal "completed", upload.status
    assert_equal "https://blossom.example/abc.png", upload.url
    assert_equal [ 3, 2, true ], [ upload.width, upload.height, upload.metadata_removed ]
    assert_nil upload.file_path
    refute File.exist?(path), "staged file should be cleaned up"
  end

  def test_one_failing_file_does_not_affect_the_others
    ok_first = staged_upload(filename: "a.png")
    boom = staged_upload(filename: "b.png", contents: MediaSamples.png(width: 7))
    ok_last = staged_upload(filename: "c.png")

    uploader = lambda do |media|
      raise Nostr::BlossomUploaderService::UploadError, "server said no" if media.width == 7

      "https://blossom.example/ok.png"
    end

    with_uploader(uploader) do
      [ ok_first, boom, ok_last ].each { |u| BlossomUploadJob.perform_now(u.id) }
    end

    assert_equal "completed", ok_first.reload.status
    assert_equal "https://blossom.example/ok.png", ok_first.url

    assert_equal "failed", boom.reload.status
    assert_equal "server said no", boom.error
    assert_nil boom.url

    # The upload queued *after* the failure still runs and succeeds.
    assert_equal "completed", ok_last.reload.status
    assert_equal "https://blossom.example/ok.png", ok_last.url
  end

  def test_signing_failure_reports_an_actionable_error
    upload = staged_upload

    uploader = lambda do |_media|
      raise Nostr::BlossomUploaderService::SigningError, "Signing timed out or was rejected"
    end

    with_uploader(uploader) { BlossomUploadJob.perform_now(upload.id) }

    upload.reload
    assert_equal "failed", upload.status
    assert_match(/signer app/i, upload.error)
  end

  def test_missing_staged_file_fails_the_row_instead_of_hanging
    upload = staged_upload
    File.delete(upload.file_path)

    BlossomUploadJob.perform_now(upload.id)

    assert_equal "failed", upload.reload.status
    assert_match(/attach it again/, upload.error)
  end

  def test_stuck_row_is_failed_when_its_job_disappeared
    upload = staged_upload
    upload.update!(status: "signing")
    upload.update_columns(updated_at: (BlossomUpload::STUCK_AFTER + 1.minute).ago)

    upload.fail_if_stuck!

    assert_equal "failed", upload.reload.status
  end

  def test_a_damaged_file_is_refused_without_asking_the_signer
    upload = staged_upload(contents: MediaSamples.png.byteslice(0, 40))

    with_uploader(->(_media) { flunk "must not be uploaded" }) { BlossomUploadJob.perform_now(upload.id) }

    assert_equal "failed", upload.reload.status
    assert_match(/damaged/, upload.error)
  end

  def test_sweeping_keeps_completed_rows_and_removes_forgotten_files
    done = staged_upload
    abandoned = staged_upload
    path = abandoned.file_path
    done.complete!(Nostr::BlossomUploaderService::Result.new(url: "https://a.example/x.png", locations: [], skipped: []))
    BlossomUpload.update_all(created_at: 1.year.ago)
    orphan = BlossomUpload.staging_dir.join("orphan.clean").to_s
    File.write(orphan, "x")
    File.utime(1.day.ago.to_time, 1.day.ago.to_time, orphan)

    SweepStuckRecordsJob.perform_now

    assert BlossomUpload.exists?(done.id), "imeta tags are built from completed rows"
    refute BlossomUpload.exists?(abandoned.id)
    refute File.exist?(path)
    refute File.exist?(orphan)
  end

  private

  def staged_upload(filename: "photo.png", contents: MediaSamples.png, content_type: "image/png")
    account = build_account
    upload = BlossomUpload.create!(
      user: account.user,
      account: account,
      filename: filename,
      content_type: content_type,
      byte_size: contents.bytesize
    )
    FileUtils.mkdir_p(BlossomUpload.staging_dir)
    path = BlossomUpload.staging_dir.join("#{upload.id}-test").to_s
    File.binwrite(path, contents)
    upload.update!(file_path: path)
    upload
  end

  # Stubs Nostr::BlossomUploaderService with a double whose #upload delegates to
  # `impl.call(media)`.
  def with_uploader(impl, &block)
    service = Object.new
    service.define_singleton_method(:upload) do |path:, media:|
      raise "not the cleaned file" unless Digest::SHA256.file(path).hexdigest == media.sha256

      url = impl.call(media)
      Nostr::BlossomUploaderService::Result.new(url: url, locations: [ { "server" => "https://blossom.example", "url" => url } ], skipped: [])
    end
    stub_class_method(Nostr::BlossomUploaderService, :new, ->(*_a, **_k) { service }, &block)
  end
end
