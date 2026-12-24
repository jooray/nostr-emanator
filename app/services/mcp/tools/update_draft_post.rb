# frozen_string_literal: true

module Mcp
  module Tools
    class UpdateDraftPost < Base
      include MediaAttachments

      def self.description
        <<~DESC.strip
          Change a post that is still a DRAFT: replace its text, attach uploaded images
          or videos, or both. Without content the text stays and the media is added at
          the end. Posts that are scheduled, being signed or published are refused.
          Never signs or publishes anything.
        DESC
      end

      def self.input_schema
        {
          type: "object",
          additionalProperties: false,
          required: [ "post_id" ],
          properties: {
            post_id: { type: "integer" },
            content: { type: "string", description: "New text. Omit to keep the current one." },
            media: MediaAttachments::SCHEMA
          }
        }
      end

      def call
        post = find_user_post!(args[:post_id])
        raise InvalidParams, "nothing to change: give content, media or both" if args[:content].nil? && args[:media].blank?

        post.with_lock do
          raise AppError, "post #{post.id} is #{post.status}; only drafts can be changed" unless post.draft?

          content, alts = attach_media(args[:content] ? args[:content].to_s : post.content, post.media_alts)
          raise InvalidParams, "content must not be empty" if content.strip.empty?
          raise AppError, post.errors.full_messages.join(", ") unless post.apply_edit!(content: content, media_alts: alts)
        end

        { ok: true, post: serialize_post(post), note: "Draft updated. Nothing was signed or published." }
      end
    end
  end
end
