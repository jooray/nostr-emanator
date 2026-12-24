# frozen_string_literal: true

require "json"
require "base64"

module Nostr
  # Puts a prepared file (Media::Preparer) on Blossom servers on behalf of an
  # account, authorized by one kind-24242 event signed through the account's
  # NIP-46 remote signer (Amber).
  #
  #   HEAD /upload   BUD-06  ask first, so a refusal does not cost 99 MB
  #   PUT  /upload   BUD-02  until one server has the file
  #   PUT  /mirror   BUD-04  the others fetch their copy from that server
  #
  # One server is enough for success; the result says where the file is and who
  # refused it. The hash signed for is the hash of the bytes sent, and a server
  # that reports another one is treated as a refusal. BUD-05 /media is not used
  # for that reason: it returns a different file. Metadata is removed here first.
  #
  # Runs in BlossomUploadJob, never in a web request: `request_signature` blocks
  # until the user approves in Amber (up to 120 s) and the PUT takes its time too.
  class BlossomUploaderService
    class UploadError < StandardError; end
    # The NIP-46 signing leg failed. No server can help with that.
    class SigningError < UploadError; end

    Result = Struct.new(:url, :locations, :skipped, keyword_init: true)

    # Seconds after signing by which everything is done. With the signer's own
    # 120 s this stays inside the six minutes clients poll for.
    TIME_BUDGET = 230
    AUTH_EXPIRY = 600 # seconds the kind-24242 auth event stays valid
    MAX_RESPONSE = 64.kilobytes

    def initialize(account, progress: nil)
      @account = account
      @signer = Nostr::EventSignerService.new
      @progress = progress # ->(stage, message): surfaces step-level status (H10)
    end

    # `media` is a Media::Preparer::Result describing the file at `path`.
    def upload(path:, media:)
      raise UploadError, I18n.t("blossom_uploads.errors.account_no_signer") unless @account.has_signer?

      @path = path
      @media = media
      servers = BlossomServerList.new(@account).servers
      raise UploadError, I18n.t("blossom_uploads.errors.no_servers") if servers.empty?

      @authorization = authorization
      @deadline = now + TIME_BUDGET
      report(:uploading, I18n.t("blossom_uploads.steps.uploading"))

      refusals = []
      first = nil
      untried = servers.dup
      while first.nil? && (server = untried.shift)
        first = attempt(server, refusals) { put_blob(server) }
      end
      raise UploadError, refusals.last[:message] unless first

      report(:mirroring, I18n.t("blossom_uploads.steps.mirroring")) if untried.any?
      copies = untried.filter_map { |server| attempt(server, refusals) { copy(server, first["url"]) } }

      Result.new(url: first["url"], locations: [ first, *copies ],
                 skipped: refusals.map { |r| { "server" => r[:server], "reason" => r[:message].truncate(200) } })
    end

    private

    attr_reader :media

    def attempt(server, refusals)
      { "server" => server, "url" => yield }
    rescue UploadError => e
      Rails.logger.info("Blossom: #{server} did not take #{media.sha256}: #{e.message}")
      refusals << { server: server, message: e.message }
      nil
    rescue StandardError => e
      # Whatever a stranger's answer breaks in here, it is that server's refusal:
      # the file may already be public on another one.
      Rails.logger.warn("Blossom: #{server} answered #{media.sha256} with something unusable: #{e.class}: #{clean(e.message)}")
      refusals << { server: server, message: I18n.t("blossom_uploads.errors.invalid_response") }
      nil
    end

    # Header values and network errors arrive as raw bytes.
    def clean(text) = text.to_s.dup.force_encoding(Encoding::UTF_8).scrub("?").truncate(120)

    def report(stage, message)
      @progress&.call(stage, message)
    end

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    def put_blob(server)
      preflight(server)
      response = File.open(@path, "rb") do |io|
        request(server, :put, "/upload", body: io, limit: 180,
                headers: { "Content-Type" => media.type, "Content-Length" => media.size.to_s, "X-SHA-256" => media.sha256 })
      end
      blob_url(server, response)
    end

    # BUD-06. Optional for servers, so only an explicit refusal counts: a server
    # that does not know the request, or fails on it, still gets the real one.
    def preflight(server)
      response = request(server, :head, "/upload", limit: 10,
                         headers: { "X-SHA-256" => media.sha256, "X-Content-Type" => media.type,
                                    "X-Content-Length" => media.size.to_s }, strict: false)
      return unless response.is_a?(HTTPX::Response) && [ 401, 402, 403, 413, 415 ].include?(response.status)
      return if response.headers["x-reason"].blank?

      refuse!(response)
    end

    # BUD-04, or a second upload where the server has no /mirror.
    def copy(server, url)
      response = request(server, :put, "/mirror", limit: 60, headers: { "Content-Type" => "application/json" },
                         body: JSON.generate(url: url), strict: false)
      if response.is_a?(HTTPX::Response) && [ 404, 405, 501 ].include?(response.status)
        put_blob(server)
      else
        blob_url(server, check(response))
      end
    end

    def request(server, method, path, limit:, headers:, body: nil, strict: true)
      seconds = [ limit, @deadline - now ].min
      raise UploadError, I18n.t("blossom_uploads.errors.timed_out") if seconds < 1

      # No redirects are followed (HTTPX needs a plugin for that), and the
      # connection goes to the very addresses UrlGuard approved, so a second DNS
      # answer cannot point it at our own network.
      client = HTTPX.with(
        headers: headers.merge("Authorization" => @authorization, "Accept" => "application/json"),
        addresses: safe_addresses(server),
        max_response_body_size: MAX_RESPONSE,
        timeout: { connect_timeout: [ seconds, 15 ].min, request_timeout: seconds,
                   read_timeout: seconds, write_timeout: seconds }
      )
      response = body ? client.public_send(method, "#{server}#{path}", body: body) : client.public_send(method, "#{server}#{path}")
      strict ? check(response) : response
    rescue HTTPX::Error, SystemCallError, SocketError, IOError, OpenSSL::SSL::SSLError => e
      # HTTPX returns most failures but raises some, a refused connection among
      # them. A server that is down must not take the others with it.
      raise UploadError, I18n.t("blossom_uploads.errors.unreachable", error: clean(e.message))
    end

    # H1: servers come from user settings and from relays, so they are checked
    # here, at the last point before a connection is opened.
    def safe_addresses(server)
      Security::UrlGuard.public_addresses!(server, schemes: Security::UrlGuard.http_schemes)
    rescue Security::UrlGuard::UnsafeUrlError => e
      raise UploadError, I18n.t("blossom_uploads.errors.server_rejected", error: e.message)
    end

    def check(response)
      if response.is_a?(HTTPX::ErrorResponse)
        raise UploadError, I18n.t("blossom_uploads.errors.unreachable", error: clean(response.error&.message))
      end
      refuse!(response) unless [ 200, 201 ].include?(response.status)

      response
    end

    def refuse!(response)
      raise UploadError, I18n.t("blossom_uploads.errors.http_failed", status: response.status, reason: failure_reason(response))
    end

    # Blossom servers report rejection reasons in the X-Reason header (BUD-01).
    # H1: only that short, server-authored header is shown; response bodies are
    # logged but never surfaced, so a misdirected upload cannot be used to read
    # back an internal endpoint's output.
    def failure_reason(response)
      reason = response.headers["x-reason"]
      return clean(reason) if reason.present?

      Rails.logger.info("Blossom: rejection body #{response.body.to_s.truncate(200).inspect}")
      I18n.t("blossom_uploads.errors.generic_rejection")
    end

    # The address readers will use, from the server's blob descriptor. The
    # descriptor is a stranger's JSON that ends up in the user's post, so it has
    # to describe the file we sent, and its URL has to be a plain Blossom one;
    # otherwise the standard address (BUD-01) is used.
    def blob_url(server, response)
      descriptor = JSON.parse(response.body.to_s.dup.force_encoding(Encoding::UTF_8).scrub("?"))
      descriptor = {} unless descriptor.is_a?(Hash)
      unless descriptor["sha256"].to_s.downcase == media.sha256
        raise UploadError, I18n.t("blossom_uploads.errors.hash_mismatch")
      end

      base = descriptor["url"].to_s[%r{\Ahttps?://[A-Za-z0-9.\-]+(?::\d+)?/(?:[A-Za-z0-9._~\-]+/)*#{media.sha256}(?=(?:\.[A-Za-z0-9]{1,5})?\z)}]
      base = nil if base && (base.length > 230 || (base.start_with?("http://") && server.start_with?("https://")))
      [ base || "#{server}/#{media.sha256}", Media::Sniffer::EXTENSIONS[media.type] ].compact.join(".")
    rescue JSON::ParserError
      raise UploadError, I18n.t("blossom_uploads.errors.invalid_response")
    end

    # One signature covers the upload and every copy: BUD-04 mirrors are
    # authorized with `t=upload` and the same hash.
    def authorization
      unsigned = @signer.build_unsigned_event(
        content: "Upload blob via Emanator",
        kind: 24242,
        pubkey: @account.pubkey_hex,
        created_at: Time.now,
        tags: [
          [ "t", "upload" ],
          [ "x", media.sha256 ],
          [ "expiration", (Time.now + AUTH_EXPIRY).to_i.to_s ]
        ]
      )
      report(:signing, I18n.t("blossom_uploads.steps.approve"))
      signed = @signer.request_signature(@account, unsigned)
      raise SigningError, "Signing timed out or was rejected" unless signed

      "Nostr " + Base64.strict_encode64(JSON.generate(signed))
    end
  end
end
