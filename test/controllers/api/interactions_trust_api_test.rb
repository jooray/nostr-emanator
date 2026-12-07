# frozen_string_literal: true

require_relative "../../test_helper"

class InteractionsTrustApiTest < ActionDispatch::IntegrationTest
  include ApiTestHelper
  include CacheHelper

  def setup
    @user = create_api_user
    @account = create_signed_account(@user)
    @friend = SecureRandom.hex(32)
    @stranger = SecureRandom.hex(32)
    InteractionsCache.write_contact_list(@account.pubkey_hex, [ @friend ])
    InteractionsCache.write_events(@user, [ note(@friend, "great post"), note(@stranger, "airdrop https://x.cc") ])
  end

  def test_interactions_carry_their_trust_level_trusted_first
    api_get "/api/v1/interactions"
    assert_response :success

    levels = json["interactions"].map { |i| i.dig("trust", "level") }
    assert_equal %w[trusted checking], levels
    assert_equal "follow", json["interactions"].first.dig("trust", "reason")
  end

  def test_not_spam_moves_the_author_among_the_trusted
    api_post "/api/v1/interactions/trust", params: { pubkey: @stranger }
    assert_response :no_content
    assert_includes @user.reload.trusted_pubkeys, @stranger

    api_get "/api/v1/interactions"
    assert(json["interactions"].all? { |i| i.dig("trust", "level") == "trusted" })
  end

  def test_not_spam_rejects_a_bad_pubkey
    api_post "/api/v1/interactions/trust", params: { pubkey: "nope" }
    assert_response :unprocessable_entity
    assert_equal "invalid_pubkey", json["code"]
  end

  private

  def note(author, content)
    { "id" => SecureRandom.hex(32), "pubkey" => author, "kind" => 1, "content" => content,
      "created_at" => Time.now.to_i, "tags" => [ [ "p", @account.pubkey_hex ] ] }
  end
end
