# frozen_string_literal: true

module Media
  # Turns a staged upload into the exact bytes that will be published: type
  # settled by content, metadata removed, dimensions and SHA-256 known.
  # Rewrites the file in place.
  class Preparer
    class Rejected < StandardError; end

    Result = Struct.new(:type, :size, :sha256, :width, :height, :metadata_removed, keyword_init: true)

    def initialize(path)
      @path = path
    end

    def call
      type = Sniffer.type_of(@path)
      details =
        if Sniffer::IMAGES.include?(type) then clean_image(type)
        elsif VideoCleaner::FORMATS.key?(type) then clean_video(type)
        elsif Sniffer::EXTENSIONS.key?(type) then { type: type, metadata_removed: false }
        else raise Rejected, I18n.t("blossom_uploads.errors.type_unknown", types: BlossomUpload.allowed_types_description)
        end

      Result.new(**details, size: File.size(@path), sha256: Digest::SHA256.file(@path).hexdigest)
    end

    private

    def clean_image(type)
      image = ImageCleaner.clean(File.binread(@path), type)
      File.binwrite(@path, image.data)
      { type: type, width: image.width, height: image.height, metadata_removed: true }
    rescue ImageCleaner::Damaged
      raise Rejected, I18n.t("blossom_uploads.errors.damaged")
    end

    def clean_video(type)
      return { type: type, metadata_removed: false } unless VideoCleaner.available?

      cleaned = "#{@path}.clean"
      begin
        video = VideoCleaner.new(@path, cleaned, type).clean!
        File.rename(cleaned, @path)
      ensure
        FileUtils.rm_f(cleaned)
      end
      { type: video.type, width: video.width, height: video.height, metadata_removed: true }
    rescue VideoCleaner::Damaged
      raise Rejected, I18n.t("blossom_uploads.errors.damaged")
    end
  end
end
