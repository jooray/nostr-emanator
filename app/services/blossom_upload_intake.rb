# frozen_string_literal: true

require "fileutils"

# Accepts one uploaded file for an account: validates it, stages the bytes on
# disk, creates the BlossomUpload row and enqueues BlossomUploadJob. The web
# composer, the native app and agents (/mcp/uploads) all come through here, so
# the limits (size, allowed types, a paired signer) cannot differ between them.
class BlossomUploadIntake
  Result = Struct.new(:upload, :error, :status, keyword_init: true) do
    def ok? = upload.present?
  end

  def initialize(user, account)
    @user = user
    @account = account
  end

  # `file` is an ActionDispatch::Http::UploadedFile.
  def accept(file, alt: nil)
    return failure(I18n.t("blossom_uploads.errors.no_file")) unless file.respond_to?(:tempfile)
    return failure(I18n.t("blossom_uploads.errors.no_signer")) unless @account.has_signer?

    size = file.tempfile.size
    return failure(I18n.t("blossom_uploads.errors.empty", filename: file.original_filename)) if size.zero?

    # By content: the declared type and the name are whatever the sender wrote.
    type = Media::Sniffer.type_of(file.tempfile.path)
    return failure(I18n.t("blossom_uploads.errors.heif", filename: file.original_filename)) if type == Media::Sniffer::HEIF
    unless Media::Sniffer::EXTENSIONS.key?(type)
      return failure(I18n.t("blossom_uploads.errors.type_not_allowed",
                            filename: file.original_filename,
                            types: BlossomUpload.allowed_types_description))
    end

    limit = type.start_with?("image/") ? BlossomUpload::MAX_IMAGE_BYTES : BlossomUpload::MAX_BYTES
    if size > limit
      return failure(
        I18n.t("blossom_uploads.errors.too_large",
               filename: file.original_filename, size: human_size(size), limit: human_size(limit)),
        status: :payload_too_large
      )
    end

    BlossomUpload.sweep_stale!
    if BlossomUpload.unfinished.where(user: @user).sum(:byte_size) + size > BlossomUpload::MAX_PENDING_BYTES
      return failure(I18n.t("blossom_uploads.errors.rate_limited"), status: :too_many_requests)
    end

    upload = BlossomUpload.create!(
      user: @user,
      account: @account,
      status: "pending",
      step: I18n.t("blossom_uploads.steps.queued"),
      filename: file.original_filename.to_s.truncate(200),
      content_type: type,
      byte_size: size,
      alt: alt
    )

    begin
      stage_file!(upload, file)
    rescue SystemCallError => e # a full disk, most likely
      Rails.logger.error("BlossomUpload #{upload.id}: could not stage the file: #{e.message}")
      message = I18n.t("blossom_uploads.errors.could_not_start")
      upload.fail!(message)
      return failure(message, status: :service_unavailable)
    end
    BlossomUploadJob.perform_later(upload.id)
    Result.new(upload: upload)
  rescue ActiveRecord::RecordInvalid => e
    failure(e.record.errors.full_messages.to_sentence.presence || I18n.t("blossom_uploads.errors.could_not_start"))
  end

  private

  # Rack unlinks the multipart tempfile when the request ends, so copy the bytes
  # (streamed, never held in memory) somewhere the job can still find them.
  def stage_file!(upload, file)
    dir = BlossomUpload.staging_dir
    FileUtils.mkdir_p(dir)
    path = dir.join("#{upload.id}-#{SecureRandom.hex(8)}").to_s

    # Before the copy, so that fail! and the sweep know what to delete.
    upload.update!(file_path: path)
    File.open(path, "wb") { |dest| IO.copy_stream(file.tempfile, dest) }
  end

  def human_size(bytes) = ActiveSupport::NumberHelper.number_to_human_size(bytes)

  def failure(message, status: :unprocessable_entity) = Result.new(error: message, status: status)
end
