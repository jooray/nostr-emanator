# frozen_string_literal: true

module Mcp
  module Tools
    # The `media` argument of create_draft_post and update_draft_post: files
    # already sent to POST /mcp/uploads, linked at the end of the text.
    module MediaAttachments
      MAX_ITEMS = 10

      SCHEMA = {
        type: "array",
        maxItems: MAX_ITEMS,
        description: "Images or videos to attach. Upload each file first: POST it as multipart/form-data " \
                     "(fields file, account_id, optional alt) to /mcp/uploads on this server with the same " \
                     "bearer token, then poll GET /mcp/uploads/<id> until status is completed. Uploaded files " \
                     "are public at once and usually cannot be deleted.",
        items: {
          type: "object",
          additionalProperties: false,
          required: [ "upload_id" ],
          properties: {
            upload_id: { type: "integer", description: "id returned by /mcp/uploads." },
            alt: { type: "string", description: "What the image or video shows, for people who cannot see it." }
          }
        }
      }.freeze

      private

      # Returns [content, media_alts] with the files added. A URL the text
      # already contains stays where it is.
      def attach_media(content, alts)
        items = args[:media]
        return [ content, alts ] if items.blank?
        raise Base::InvalidParams, "media must be a list of at most #{MAX_ITEMS} items" unless items.is_a?(Array) && items.size <= MAX_ITEMS

        alts = (alts || {}).dup
        added = items.map do |item|
          raise Base::InvalidParams, "each media item needs an upload_id" unless item.is_a?(Hash) && item[:upload_id].present?

          upload = user.blossom_uploads.find_by!(id: item[:upload_id])
          raise Base::AppError, "upload #{upload.id} is #{upload.status}, not completed" unless upload.completed?

          alt = item[:alt].presence || upload.alt
          alts[upload.url] = alt if alt.present?
          upload.url
        end
        new_urls = added.uniq - Nostr::MediaTags.urls_in(content)
        [ [ content.strip.presence, new_urls.join("\n").presence ].compact.join("\n\n"), alts ]
      end
    end
  end
end
