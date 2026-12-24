# frozen_string_literal: true

module Nostr
  # Which Blossom servers an account's media goes to, the first that exists:
  #
  #   1. the server set for the account in Emanator, and no other: a copy
  #      elsewhere could not be taken back
  #   2. the account's own published list (BUD-03, kind 10063)
  #   3. the configured defaults
  #
  # The first that accepts the file is the one linked in the post; the rest get
  # a copy.
  class BlossomServerList
    KIND = 10_063
    CACHE_TTL = 1.hour
    # "No list" is remembered for less: it also covers relays being down.
    EMPTY_TTL = 10.minutes
    RELAY_LIMIT = 6
    TIMEOUT = 4

    def self.defaults
      Array(config[:servers]).filter_map { |url| normalize(url) }
    end

    def self.config = Rails.application.config_for(:emanator).fetch(:blossom)

    # Origin only, because that is what BUD-03 lists: paths are ours to add.
    def self.normalize(url)
      uri = URI.parse(url.to_s.strip)
      return unless uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil?

      port = uri.port == uri.default_port ? "" : ":#{uri.port}"
      "#{uri.scheme}://#{uri.host.downcase}#{port}"
    rescue URI::InvalidURIError
      nil
    end

    def initialize(account)
      @account = account
    end

    def servers
      chosen = self.class.normalize(@account.blossom_server)
      return [ chosen ] if chosen

      (published.presence || self.class.defaults).uniq.first(self.class.config.fetch(:max_servers))
    end

    private

    def published
      key = "blossom_servers/#{@account.pubkey_hex}"
      cached = Rails.cache.read(key)
      return cached if cached

      fetch.tap { |list| Rails.cache.write(key, list, expires_in: list.any? ? CACHE_TTL : EMPTY_TTL) }
    end

    # Replaceable events drift between relays, so ask several and keep the newest.
    def fetch
      filter = { "kinds" => [ KIND ], "authors" => [ @account.pubkey_hex ], "limit" => 1 }
      threads = relays.map do |relay|
        Thread.new do
          RelayQuery.run(relay, filter, timeout: TIMEOUT, kind: KIND, author: @account.pubkey_hex)
        rescue StandardError => e
          Rails.logger.info("Blossom: no server list from #{relay}: #{e.class}")
          nil
        end
      end
      newest = threads.flat_map { |thread| Array(thread.value) }.max_by { |event| event["created_at"].to_i }
      Array(newest&.dig("tags"))
        .filter_map { |tag| self.class.normalize(tag[1]) if tag.is_a?(Array) && tag[0] == "server" }
        .select { |url| Security::UrlGuard.http_schemes.include?(URI.parse(url).scheme) }
        .uniq
    end

    def relays
      configured = Rails.application.config_for(:emanator).dig(:nostr, :relays).to_a
      (configured + Array(@account.write_relays)).uniq.first(RELAY_LIMIT)
                                                 .select { |url| Security::UrlGuard.safe_relay?(url) }
    end
  end
end
