# frozen_string_literal: true

require_relative "../../jobs/job_test_helper"

# NIP-92: every way a post gets signed carries imeta tags for its media.
class MediaTagsTest < ActiveSupport::TestCase
  include JobTestHelper
  include ActiveJob::TestHelper

  setup do
    @account = build_account
    @upload = completed_upload(@account)
  end

  def completed_upload(account, sha: SecureRandom.hex(32), **attrs)
    BlossomUpload.create!({ user: account.user, account: account, status: "completed", content_type: "image/jpeg",
                            byte_size: 1234, width: 640, height: 480, sha256: sha, url: "https://a.example/#{sha}.jpg",
                            locations: [ { "server" => "https://a.example", "url" => "https://a.example/#{sha}.jpg" },
                                         { "server" => "https://b.example", "url" => "https://b.example/#{sha}.jpg" } ] }.merge(attrs))
  end

  def expected(alt: nil, url: @upload.url, other: "https://b.example/#{@upload.sha256}.jpg")
    [ "imeta", "url #{url}", "m image/jpeg", "x #{@upload.sha256}", "size 1234", "dim 640x480",
      *("alt #{alt}" if alt), "fallback #{other}" ]
  end

  def imeta(event) = event["tags"].select { |t| t[0] == "imeta" }

  test "scheduling signs the note and its repost with imeta" do
    post = @account.posts.create!(content: "Look: #{@upload.url}.", media_alts: { @upload.url => "  a\n cat " })
    other = @account.user.accounts.create!(pubkey_hex: SecureRandom.hex(32), signer_pubkey: SecureRandom.hex(32),
                                           app_privkey: SecureRandom.hex(32))
    result = Posts::Scheduler.new(post).schedule(scheduled_at: 1.hour.from_now, repost_account_ids: [ other.id ])

    assert result.ok?, result.error
    assert_equal [ expected(alt: "a cat") ], imeta(post.reload.unsigned_event)
    assert_equal Nostr::EventValidator.event_id(post.unsigned_event), post.unsigned_event["id"]
    embedded = JSON.parse(post.reposts.first.unsigned_event["content"])
    assert_equal [ expected(alt: "a cat") ], imeta(embedded)
  end

  test "a reply and a note signed again carry it too" do
    reply = @account.posts.create!(content: @upload.url, is_reply: true, reply_to_event_id: "a" * 64, reply_to_pubkey: "b" * 64)
    reply.start_reply_signing!
    assert_equal [ expected ], imeta(reply.unsigned_event)

    failed = @account.posts.create!(content: @upload.url, status: :failed, scheduled_at: 1.hour.ago)
    failed.retry_signing!
    assert_equal [ expected ], imeta(failed.unsigned_event)
  end

  test "a link to a copy is described under the address in the text" do
    copy = "https://b.example/#{@upload.sha256}.jpg"
    tags = Nostr::MediaTags.tags_for("(#{copy})", user: @account.user)
    assert_equal [ expected(url: copy, other: @upload.url) ], tags
  end

  test "nothing is claimed about files we do not know" do
    stranger = completed_upload(build_account)
    elsewhere = "https://evil.example/#{@upload.sha256}.jpg"
    unfinished = completed_upload(@account, status: "uploading")
    text = "#{stranger.url} #{elsewhere} #{unfinished.url} https://x.example/pic.png"
    assert_empty Nostr::MediaTags.tags_for(text, user: @account.user)
  end

  test "a description alone is enough for a linked picture" do
    url = "https://x.example/pic.png"
    assert_equal [ [ "imeta", "url #{url}", "alt a dog" ] ],
                 Nostr::MediaTags.tags_for("see #{url}", user: @account.user, alts: { url => "a dog" })
  end

  test "descriptions of removed pictures are dropped, and a changed one voids the signature request" do
    post = @account.posts.create!(content: "x #{@upload.url}", media_alts: { @upload.url => "cat", "https://gone.example/a.png" => "x" })
    assert_equal({ @upload.url => "cat" }, post.media_alts)

    Posts::Scheduler.new(post).schedule(scheduled_at: 1.hour.from_now)
    assert_equal :updated, post.reload.apply_edit!("content" => post.content, "media_alts" => { @upload.url => "cat" })
    assert_equal :invalidated, post.apply_edit!("media_alts" => { @upload.url => "black cat" })
    assert_nil post.reload.unsigned_event
    assert post.draft?
  end
end
