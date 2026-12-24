# frozen_string_literal: true

module Nostr
  # NIP-92 `imeta` tags for the media linked in a note, so clients can reserve
  # the right space, read the description aloud and check the file they got.
  #
  # Built from the text at signing time rather than stored with the post: any
  # client that puts a URL in the text (web, Android app, agent) gets the tag,
  # and deleting the URL from the text removes it.
  module MediaTags
    URL = %r{https?://[^\s<>"]+}
    TRAILING = /[.,;:!?)\]}'*_]+\z/

    module_function

    def tags_for(content, user:, alts: {})
      urls = urls_in(content)
      return [] if urls.empty?

      uploads = uploads_by_url(urls, user)
      urls.filter_map do |url|
        alt = alts&.dig(url)
        if uploads[url]
          imeta(uploads[url], url: url, alt: alt)
        elsif alt.present?
          [ "imeta", "url #{url}", "alt #{alt}" ]
        end
      end
    end

    def urls_in(content)
      content.to_s.scan(URL).map { |url| url.sub(TRAILING, "") }.uniq
    end

    # NIP-92 with NIP-94 field names. `url` has to be exactly what the text says.
    def imeta(upload, url: upload.url, alt: upload.alt)
      fields = { "url" => url, "m" => upload.content_type, "x" => upload.sha256, "size" => upload.byte_size }
      fields["dim"] = "#{upload.width}x#{upload.height}" if upload.width && upload.height
      fields["alt"] = alt if alt.present?
      tag = fields.compact.map { |name, value| "#{name} #{value}" }
      elsewhere = urls_of(upload) - [ url ]
      [ "imeta", *tag, *elsewhere.map { |other| "fallback #{other}" } ]
    end

    # Matched by hash as well as by URL, so a link to one of the copies counts.
    def uploads_by_url(urls, user)
      hashes = urls.filter_map { |url| url[/\b[0-9a-f]{64}\b/] }
      candidates = user.blossom_uploads.completed
      found = candidates.where(url: urls).or(candidates.where(sha256: hashes)).order(:id)
      found.each_with_object({}) { |upload, map| urls_of(upload).each { |url| map[url] = upload } }
    end

    def urls_of(upload)
      [ upload.url, *Array(upload.locations).map { |place| place["url"] } ].compact.uniq
    end
  end
end
