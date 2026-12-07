# frozen_string_literal: true

require_relative "../test_helper"

class InteractionsTrustTest < ActionDispatch::IntegrationTest
  include NostrTestHelper
  include SessionHelper
  include CacheHelper

  def setup
    @user = create_signed_in_user
    @account = @user.accounts.create!(pubkey_hex: SecureRandom.hex(32), npub: "npub_main", display_name: "Main",
      signer_pubkey: SecureRandom.hex(32), app_privkey: SecureRandom.hex(32))
    @friend = SecureRandom.hex(32)
    @spammer = SecureRandom.hex(32)
    InteractionsCache.write_contact_list(@account.pubkey_hex, [ @friend ])
    InteractionsCache.write_profile(@spammer, {})
    Rails.cache.write(Trust::WebOfTrust.score_key(@user.id, @spammer), 0)
    InteractionsCache.write_events(@user, [
      note(@friend, "from a friend"),
      note(@spammer, "EntEr your AddreSs to cHeck: https://evil.cc")
    ])
  end

  def test_strangers_sit_in_a_collapsed_unknown_section_labelled_as_spam
    get interactions_path

    assert_response :success
    trusted, unknown = response.body.split('id="interactions_unknown"', 2)
    assert_match(/from a friend/, trusted)
    refute_match(/evil\.cc/, trusted)
    assert_match(/evil\.cc/, unknown)
    assert_match(/Likely spam/, unknown)
    assert_match(/Not spam/, unknown)
  end

  def test_not_spam_allowlists_the_author
    post trust_interactions_path, params: { pubkey: @spammer }, as: :json

    assert_response :no_content
    assert_includes @user.reload.trusted_pubkeys, @spammer
  end

  private

  def note(author, content)
    { "id" => SecureRandom.hex(32), "pubkey" => author, "kind" => 1, "content" => content,
      "created_at" => Time.now.to_i, "tags" => [ [ "p", @account.pubkey_hex ] ] }
  end
end
