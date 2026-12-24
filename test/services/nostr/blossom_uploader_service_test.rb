# frozen_string_literal: true

require_relative "../../jobs/job_test_helper"

# Against a real HTTP server on loopback, so what is checked is what goes over
# the wire.
class BlossomUploaderServiceTest < ActiveSupport::TestCase
  include JobTestHelper

  def setup
    @servers = []
    @signed = []
    @account = build_account
    @file = MediaSamples.file(MediaSamples::JPEG)
    @media = Media::Preparer.new(@file.path).call
  end

  def teardown = @servers.each(&:stop)

  def server(**behaviour) = FakeBlossomServer.new(**behaviour).tap { |s| @servers << s }

  def upload(*servers, progress: nil)
    signer = Nostr::EventSignerService.new
    signed = @signed
    signer.define_singleton_method(:request_signature) do |_account, unsigned|
      signed << unsigned
      unsigned.merge("sig" => "b" * 128)
    end
    list = Struct.new(:servers).new(servers.map { |s| s.is_a?(String) ? s : s.url })
    stub_class_method(Nostr::EventSignerService, :new, ->(*, **) { signer }) do
      stub_class_method(Nostr::BlossomServerList, :new, ->(*) { list }) do
        Nostr::BlossomUploaderService.new(@account, progress: progress).upload(path: @file.path, media: @media)
      end
    end
  end

  test "uploads to the first server and mirrors to the rest with one signature" do
    first, second = server, server
    result = upload(first, second)

    assert_equal "#{first.url}/#{@media.sha256}.jpg", result.url
    assert_equal [ first.url, second.url ], result.locations.map { |l| l["server"] }
    assert_empty result.skipped
    assert_equal [ "HEAD /upload", "PUT /upload", "GET /#{@media.sha256}.jpg" ], first.verbs
    assert_equal [ "PUT /mirror" ], second.verbs
    assert_equal MediaSamples::JPEG, second.blobs[@media.sha256]
    assert_equal 1, @signed.size
  end

  test "the authorization is a kind 24242 event for this file, for a limited time" do
    blossom = server
    upload(blossom)

    header = blossom.requests.last[:headers]["authorization"]
    event = JSON.parse(Base64.strict_decode64(header.delete_prefix("Nostr ")))
    tags = event["tags"].to_h
    assert_equal [ 24242, @account.pubkey_hex, "upload", @media.sha256 ], [ event["kind"], event["pubkey"], tags["t"], tags["x"] ]
    assert_in_delta 10.minutes.from_now.to_i, tags["expiration"].to_i, 5
    assert_equal @media.sha256, blossom.requests.first[:headers]["x-sha-256"]
    assert_equal "image/jpeg", blossom.requests.last[:headers]["content-type"]
  end

  test "a refusal in the preflight spares the upload and the next server is used" do
    strict, open = server(refuse: [ 401, "Pubkey not authorized" ]), server
    result = upload(strict, open)

    assert_equal [ "HEAD /upload" ], strict.verbs
    assert_equal "#{open.url}/#{@media.sha256}.jpg", result.url
    assert_equal strict.url, result.skipped.first["server"]
    assert_match(/Pubkey not authorized/, result.skipped.first["reason"])
  end

  test "a server without mirroring gets the file itself" do
    first, second = server, server(no_mirror: true)
    assert_equal 2, upload(first, second).locations.size
    assert_equal [ "PUT /mirror", "HEAD /upload", "PUT /upload" ], second.verbs
  end

  test "a failing copy does not fail the upload" do
    result = upload(server, server(refuse: [ 507, nil ]))
    assert_equal 1, result.locations.size
    assert_equal 1, result.skipped.size
  end

  test "a server that is down is skipped, first or last" do
    dead = FakeBlossomServer.new
    port = URI(dead.url).port
    dead.stop
    [ "http://127.0.0.1:#{port}", "http://localhost:#{port}" ].each do |down|
      up = server
      assert_equal "#{up.url}/#{@media.sha256}.jpg", upload(down, up).url
      assert_equal [ down ], upload(up, down).skipped.map { |s| s["server"] }
      assert_match(/reach/, assert_raises(Nostr::BlossomUploaderService::UploadError) { upload(down) }.message)
    end
  end

  # The answers are a stranger's bytes. In Slovak on purpose: the reason is put
  # into a sentence that has diacritics of its own.
  test "no answer from one server can undo the upload to another" do
    answers = {
      "accents in the reason" => [ 403, "", { "X-Reason" => "účet nemá prístup" } ],
      "invalid bytes in the reason" => [ 403, "", { "X-Reason" => "bad \xFF\xFE".b } ],
      "broken gzip" => [ 200, "not gzip", { "Content-Encoding" => "gzip" } ]
    }
    I18n.with_locale(:sk) do
      answers.each do |name, raw|
        good = server
        [ [ good, server(raw: raw) ], [ server(raw: raw), good ] ].each do |order|
          result = upload(*order)
          assert_includes result.locations.map { |l| l["server"] }, good.url, name
          assert JSON.generate(result.skipped), name
          assert result.skipped.all? { |s| s["reason"].encoding == Encoding::UTF_8 && s["reason"].valid_encoding? }, name
        end
      end
      assert_match(/účet nemá prístup/, upload(server, server(raw: answers.values.first)).skipped.first["reason"])
    end

    odd = server(raw: [ 200, %({"sha256":"#{@media.sha256}","url":"https://a.example/\xFF"}).b ])
    assert_equal "#{odd.url}/#{@media.sha256}.jpg", upload(odd).url, "an unreadable address is replaced by the standard one"
  end

  test "all servers refusing is an error that never quotes a response body" do
    error = assert_raises(Nostr::BlossomUploaderService::UploadError) { upload(server(refuse: [ 500, nil ])) }
    refute_match(/internal detail/, error.message)
  end

  test "a server that reports another hash is not believed" do
    error = assert_raises(Nostr::BlossomUploaderService::UploadError) { upload(server(corrupt: true)) }
    assert_match(/different file/, error.message)
  end

  test "redirects are not followed" do
    inside = server
    assert_raises(Nostr::BlossomUploaderService::UploadError) { upload(server(redirect: "#{inside.url}/upload")) }
    assert_empty inside.requests
  end

  test "the server's url is used only when it is a plain address of this blob" do
    ours = ->(s) { "#{s.url}/#{@media.sha256}.jpg" }
    [ "javascript:alert(1)//%s", "http://cdn.example/x\n\nBuy now http://evil.example/%s.jpg", "http://cdn.example/other.jpg",
      "http://u:p@cdn.example/%s.jpg", "http://cdn.example/%s.jpg?x=<b>" ].each do |url|
      blossom = server(url: ->(sha) { url.sub("%s", sha) })
      assert_equal ours.call(blossom), upload(blossom).url, url
    end

    cdn = server(url: ->(sha) { "http://cdn.example/media/#{sha}.bin" })
    assert_equal "http://cdn.example/media/#{@media.sha256}.jpg", upload(cdn).url
  end

  test "private addresses are refused before any connection" do
    inside = server
    with_private_networks(false) do
      [ inside.url, "https://127.0.0.1", "https://169.254.169.254", "https://[::1]" ].each do |url|
        assert_raises(Nostr::BlossomUploaderService::UploadError, url) { upload(url) }
      end
    end
    assert_empty inside.requests
  end

  test "the connection goes to the address that was checked" do
    seen = nil
    with_private_networks(false) do
      stub_class_method(Security::UrlGuard, :resolve, ->(_host) { [ "2606:4700::1", "93.184.216.34" ] }) do
        stub_class_method(HTTPX, :with, ->(**options) { seen = options[:addresses]; raise "stop here" }) do
          assert_raises(Nostr::BlossomUploaderService::UploadError) { upload("https://blossom.example") }
        end
      end
    end
    assert_equal [ "2606:4700::1", "93.184.216.34" ], seen
  end

  test "a rejected signature contacts nobody" do
    blossom = server
    signer = Nostr::EventSignerService.new
    signer.define_singleton_method(:request_signature) { |*| nil }
    @account.blossom_server = blossom.url
    stub_class_method(Nostr::EventSignerService, :new, ->(*, **) { signer }) do
      stub_class_method(Nostr::RelayQuery, :run, ->(*, **) { [] }) do
        assert_raises(Nostr::BlossomUploaderService::SigningError) do
          Nostr::BlossomUploaderService.new(@account).upload(path: @file.path, media: @media)
        end
      end
    end
    assert_empty blossom.requests
  end

  private

  def with_private_networks(allowed)
    config = Rails.application.config.x
    before = config.allow_private_network_urls
    config.allow_private_network_urls = allowed
    yield
  ensure
    config.allow_private_network_urls = before
  end
end
