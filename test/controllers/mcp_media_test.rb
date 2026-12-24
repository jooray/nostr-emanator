# frozen_string_literal: true

require_relative "../test_helper"

# An agent attaches a picture: upload over HTTP, then create or change a draft.
class McpMediaTest < ActionDispatch::IntegrationTest
  include ApiTestHelper
  include ActiveJob::TestHelper

  setup do
    @user = create_api_user
    @account = create_signed_account(@user)
    @token = ApiToken.generate(@user, name: "agent").plain_token
  end

  teardown { BlossomUpload.find_each(&:purge_file!) }

  def headers(token = @token) = { "Authorization" => "Bearer #{token}" }

  def send_file(account: @account, bytes: MediaSamples.jpeg, name: "photo.jpg", token: @token, **params)
    post "/mcp/uploads", headers: headers(token),
         params: { account_id: account.id, file: MediaSamples.uploaded(bytes, name: name, type: "image/jpeg"), **params }
  end

  def call_tool(name, **arguments)
    post "/mcp", headers: headers.merge("Content-Type" => "application/json"),
         params: { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: name, arguments: arguments } }.to_json
    body = JSON.parse(response.body)
    body["error"] || JSON.parse(body.dig("result", "content", 0, "text"))
  end

  def completed(**attrs)
    sha = SecureRandom.hex(32)
    @user.blossom_uploads.create!({ account: @account, status: "completed", content_type: "image/jpeg", byte_size: 9, sha256: sha,
                                    url: "https://a.example/#{sha}.jpg", width: 1, height: 1 }.merge(attrs))
  end

  test "upload, poll, and get the URL with imeta" do
    blossom = FakeBlossomServer.new
    @account.update!(blossom_server: blossom.url)
    assert_enqueued_with(job: BlossomUploadJob) { send_file(alt: "a cat") }
    assert_response :accepted
    status_url = json["status_url"]

    Nostr::EventSignerService.class_eval do
      alias_method :real_request_signature, :request_signature
      define_method(:request_signature) { |_account, unsigned| unsigned.merge("sig" => "0" * 128) }
    end
    override(Nostr::RelayQuery, :run, []) { perform_enqueued_jobs(only: BlossomUploadJob) }

    get status_url, headers: headers
    assert_equal "completed", json["status"], json["error"]
    sha = Digest::SHA256.hexdigest(blossom.blobs.values.first)
    refute_includes blossom.blobs.values.first, MediaSamples::GPS, "the location must not leave this server"
    assert_equal "#{blossom.url}/#{sha}.jpg", json["url"]
    assert_equal [ "imeta", "url #{json["url"]}", "m image/jpeg", "x #{sha}", "size #{json["byte_size"]}", "dim 1x1", "alt a cat" ], json["imeta"]
    assert_equal [ "127.0.0.1" ], json["servers"]
    assert_empty Dir.glob(BlossomUpload.staging_dir.join("*")), "staged file must be gone"
  ensure
    Nostr::EventSignerService.class_eval { alias_method :request_signature, :real_request_signature } if Nostr::EventSignerService.method_defined?(:real_request_signature)
    blossom&.stop
  end

  test "only an agent token, and only for its own accounts and uploads" do
    stranger = create_signed_account(User.create!(pubkey_hex: SecureRandom.hex(32), npub: "npub_other"))
    send_file(account: stranger)
    assert_response :not_found

    [ nil, "emn_wrong", @device_token.plain_token ].each do |token|
      send_file(token: token)
      assert_response :unauthorized
    end
    assert_equal 0, BlossomUpload.count

    theirs = BlossomUpload.create!(user: stranger.user, account: stranger, status: "completed", content_type: "image/png",
                                   byte_size: 1, sha256: "a" * 64, url: "https://a.example/#{"a" * 64}.png")
    get "/mcp/uploads/#{theirs.id}", headers: headers
    assert_response :not_found
    assert call_tool("create_draft_post", account_id: @account.id, content: "x", media: [ { upload_id: theirs.id } ])["code"]
    assert_equal 0, Post.count
  end

  test "content decides the type, not the name" do
    [ "<svg onload='alert(1)' xmlns='http://www.w3.org/2000/svg'/>", "<html><script>1</script></html>" ].each do |bytes|
      send_file(bytes: bytes)
      assert_response :unprocessable_entity
    end
    send_file(bytes: "\0\0\0\x18ftypheic\0\0\0\0")
    assert_match(/HEIC/, json["error"])
    post "/mcp/uploads", headers: headers, params: { account_id: @account.id, file: "just text" }
    assert_response :unprocessable_entity
  end

  test "an account id that is not a number is not found" do
    post "/mcp/uploads", headers: headers, params: { account_id: [ @account.id ], file: "x" }
    assert_response :not_found
  end

  test "a full disk leaves neither a file nor a waiting row" do
    before = Dir.children(BlossomUpload.staging_dir) if BlossomUpload.staging_dir.exist?
    original = IO.method(:copy_stream)
    IO.define_singleton_method(:copy_stream) do |from, to, *rest|
      next original.call(from, to, *rest) unless to.is_a?(File) && to.path.include?("blossom_uploads")

      to.write("half")
      raise Errno::ENOSPC
    end
    send_file
    assert_response :service_unavailable
    assert_equal "failed", json["status"]
    assert_equal [ "failed", nil ], BlossomUpload.last.values_at(:status, :file_path)
    assert_equal before.to_a.sort, Dir.children(BlossomUpload.staging_dir).sort
  ensure
    IO.define_singleton_method(:copy_stream, original)
  end

  test "one user cannot fill the disk" do
    @user.blossom_uploads.create!(account: @account, content_type: "video/mp4", byte_size: BlossomUpload::MAX_BYTES, status: "pending")
    before = BlossomUpload::MAX_PENDING_BYTES
    BlossomUpload.send(:remove_const, :MAX_PENDING_BYTES)
    BlossomUpload.const_set(:MAX_PENDING_BYTES, BlossomUpload::MAX_BYTES)
    send_file
    assert_response :too_many_requests
  ensure
    BlossomUpload.send(:remove_const, :MAX_PENDING_BYTES)
    BlossomUpload.const_set(:MAX_PENDING_BYTES, before)
  end

  test "create_draft_post adds the URL and the description" do
    upload = completed(alt: "from the upload")
    post = call_tool("create_draft_post", account_id: @account.id, content: "Hello", media: [ { upload_id: upload.id } ])["post"]
    assert_equal "Hello\n\n#{upload.url}", post["content"]
    assert_equal "draft", post["status"]
    assert_includes post["media"].first, "alt from the upload"

    only_picture = call_tool("create_draft_post", account_id: @account.id, content: "", media: [ { upload_id: upload.id, alt: "own" } ])["post"]
    assert_equal upload.url, only_picture["content"]
    assert_includes only_picture["media"].first, "alt own"
  end

  test "an existing draft can get a picture, and nothing else can" do
    first, second = completed, completed
    draft = @account.posts.create!(content: "Text #{first.url}", media_alts: { first.url => "one" })
    post = call_tool("update_draft_post", post_id: draft.id, media: [ { upload_id: first.id }, { upload_id: second.id, alt: "two" } ])["post"]
    assert_equal "Text #{first.url}\n\n#{second.url}", post["content"]
    assert_equal({ first.url => "one", second.url => "two" }, draft.reload.media_alts)

    call_tool("update_draft_post", post_id: draft.id, content: "New text")
    assert_equal "New text", draft.reload.content

    draft.update!(status: :scheduled, scheduled_at: 1.hour.from_now)
    assert_match(/only drafts/, call_tool("update_draft_post", post_id: draft.id, content: "x")["message"])
    assert_equal "New text", draft.reload.content
  end

  test "an unfinished upload cannot be attached" do
    upload = completed(status: "signing")
    answer = call_tool("create_draft_post", account_id: @account.id, content: "x", media: [ { upload_id: upload.id } ])
    assert_match(/not completed/, answer["message"])
  end
end
