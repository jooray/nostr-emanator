# frozen_string_literal: true

require_relative "../test_helper"

# Pairing completes as soon as the signer answers; the kind-0 profile is fetched
# from relays in the background afterwards. The account header therefore has to
# be able to start out nameless and fill itself in — two halves, both checked
# here: the Turbo stream the job broadcasts into, and the settle poll that covers
# a broadcast which lands before the page has subscribed.
class AccountsProfileHeaderTest < ActionDispatch::IntegrationTest
  include NostrTestHelper
  include SessionHelper

  def setup
    @user = create_signed_in_user
  end

  def paired_account(**attrs)
    @user.accounts.create!({
      pubkey_hex: SecureRandom.hex(32),
      signer_pubkey: SecureRandom.hex(32),
      app_privkey: SecureRandom.hex(32),
      app_pubkey: SecureRandom.hex(32)
    }.merge(attrs))
  end

  def test_a_profile_less_account_waits_instead_of_presenting_the_npub_as_its_name
    account = paired_account

    get account_path(account)

    assert_response :success
    assert_match "Unnamed Account", response.body
    assert_match "Fetching the profile from relays", response.body
    assert_match %(id="profile_header_account_#{account.id}"), response.body
    assert_match %(data-controller="profile-settle"), response.body
    # Without the stream the job has nothing to replace.
    assert_match "turbo-cable-stream-source", response.body
  end

  def test_a_known_profile_does_not_wait
    account = paired_account(display_name: "Routstr-Confidential", username: "Routstr-Confidential")

    get account_path(account)

    assert_response :success
    assert_match "Routstr-Confidential", response.body
    refute_match "Fetching the profile from relays", response.body
    refute_match "profile-settle", response.body
  end

  def test_the_header_hands_the_remaining_attempts_back_down
    account = paired_account

    get profile_header_account_path(account, attempts: 3)

    assert_response :success
    assert_match %(data-controller="profile-settle"), response.body
    assert_match %(data-profile-settle-attempts-value="3"), response.body
    assert_match profile_header_account_path(account), response.body
    assert_equal "no-store", response.headers["Cache-Control"]
  end

  # The poll must end even when the profile never arrives (an identity with no
  # kind 0, or relays that are all down) — and once it has, stop claiming to be
  # fetching something.
  def test_the_header_stops_asking_when_the_attempts_are_spent
    account = paired_account

    get profile_header_account_path(account, attempts: 0)

    assert_response :success
    assert_match "Unnamed Account", response.body
    refute_match "profile-settle", response.body
    refute_match "Fetching the profile from relays", response.body
  end

  def test_the_header_answers_with_the_profile_once_it_has_landed
    account = paired_account(display_name: "Routstr-Confidential", picture_url: "https://example.com/a.png")

    get profile_header_account_path(account)

    assert_response :success
    assert_match "Routstr-Confidential", response.body
    refute_match "profile-settle", response.body
    refute_match "Fetching the profile from relays", response.body
  end

  # Account ids are sequential, so an unscoped header lookup would hand another
  # user's identity (and its cached profile) to anyone guessing ids.
  def test_a_strangers_header_is_not_reachable
    other = User.create!(pubkey_hex: SecureRandom.hex(32), npub: "npub1#{SecureRandom.hex(8)}")
    theirs = other.accounts.create!(
      pubkey_hex: SecureRandom.hex(32), signer_pubkey: SecureRandom.hex(32),
      app_privkey: SecureRandom.hex(32), app_pubkey: SecureRandom.hex(32)
    )

    get profile_header_account_path(theirs)

    assert_response :not_found
  end
end
