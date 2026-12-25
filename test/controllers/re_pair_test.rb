# frozen_string_literal: true

require_relative "../test_helper"

class RePairTest < ActionDispatch::IntegrationTest
  include NostrTestHelper
  include SessionHelper

  def setup
    @user = create_signed_in_user
    @a = paired_account
    @b = paired_account
  end

  def test_two_accounts_can_be_re_paired_side_by_side
    first = open_page(@a)
    second = open_page(@b)
    refute_equal first, second
    assert first.reload.consumed_at.nil?, "opening the second page must not kill the first QR"

    answer(first, @a)
    assert poll(@a)["paired"]
    refute poll(@b)["paired"]

    answer(second, @b)
    assert poll(@b)["paired"]
  end

  # The old page may be the one the user is scanning, so it keeps working.
  def test_a_second_load_leaves_the_first_qr_alive
    first = open_page(@a)
    first_poll = @poll_url
    refute_equal first, open_page(@a)

    answer(first, @a)
    post first_poll
    assert JSON.parse(response.body)["paired"]
  end

  def test_more_pages_than_any_cookie_limit
    first = open_page(@a)
    first_poll = @poll_url
    8.times { open_page(paired_account) }
    answer(first, @a)
    post first_poll
    assert JSON.parse(response.body)["paired"]
  end

  def test_the_wrong_key_is_still_refused
    session = open_page(@a)
    answer(session, @b)
    result = poll(@a)
    refute result["paired"]
    assert result["error"].present?
    refute_equal session.authenticated_pubkey, @a.reload.signer_pubkey
  end

  def test_a_token_works_only_for_its_account_and_user
    session = open_page(@a)
    answer(session, @a)
    token = Rack::Utils.parse_query(URI(@poll_url).query)["token"]

    post re_pair_poll_account_path(@b, token: token)
    assert JSON.parse(response.body)["expired"]
    other = Accounts::Pairing.token_for(User.new(id: @user.id + 1), @a, session.session_id)
    [ other, "junk", nil ].each do |bad|
      post re_pair_poll_account_path(@a, token: bad)
      assert JSON.parse(response.body)["expired"], bad.inspect
    end
    assert session.reload.consumed_at.nil?
  end

  # The session_id is a secret, and URLs are written to access logs.
  def test_the_poll_url_does_not_reveal_the_session_id
    session = open_page(@a)
    token = Rack::Utils.parse_query(URI(@poll_url).query)["token"]
    readable = token + Base64.decode64(token.split("--").first.tr("-_", "+/"))
    assert_includes readable, session.id.to_s
    refute_includes readable, session.session_id
    refute_includes response.body, session.session_id
  end

  def test_an_old_page_says_expired
    open_page(@a)
    travel 1.hour do
      assert poll(@a)["expired"]
    end
  end

  def test_re_pairing_leaves_an_open_add_account_page_alone
    get new_account_path
    adding = NostrAuthSession.order(:id).last
    open_page(@a)
    assert adding.reload.consumed_at.nil?
    post account_pair_poll_path
    refute JSON.parse(response.body)["expired"]
  end

  def test_one_user_cannot_hold_more_than_a_few_open_pairings
    Accounts::Pairing::MAX_OPEN_PER_USER.times { open_page(@a) }
    assert_no_difference -> { NostrAuthSession.count } do
      [ re_pair_account_path(@a), new_account_path ].each do |page|
        get page
        assert_redirected_to accounts_path
        assert_equal I18n.t("accounts.pairing_rate_limited"), flash[:alert]
      end
    end

    # Someone else still gets in, and an answered or expired page frees its place.
    assert Accounts::Pairing.start(create_nostr_user)
    answer(NostrAuthSession.active.pairings_of(@user).last, @a)
    open_page(@a)
    travel(1.hour) { open_page(@a) }
  end

  # What account_pairing_controller.js takes for "signed out".
  def test_a_signed_out_page_gets_a_redirect_or_422_never_a_json_answer
    ActionController::Base.allow_forgery_protection = true
    open_page(@a)
    csrf = { "X-CSRF-Token" => css_select("meta[name='csrf-token']").first["content"] }
    post @poll_url, headers: csrf
    assert_response :success

    @user.reload.increment!(:session_version) # signed out in another browser
    post @poll_url, headers: csrf
    assert_redirected_to nostr_login_path

    delete logout_path, headers: csrf # signed out in this one
    post @poll_url, headers: csrf
    assert_response :unprocessable_content
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  private

  def paired_account
    @user.accounts.create!(pubkey_hex: SecureRandom.hex(32), display_name: "Paired",
      signer_pubkey: SecureRandom.hex(32), signer_relay: "wss://relay.example.com")
  end

  def open_page(account)
    get re_pair_account_path(account)
    assert_response :success
    @poll_url = css_select("[data-controller='account-pairing']").first["data-account-pairing-poll-url-value"]
    (@polls ||= {})[account.id] = @poll_url
    NostrAuthSession.order(:id).last
  end

  def answer(session, account)
    session.update!(authenticated_pubkey: SecureRandom.hex(32), authenticated_user_pubkey: account.pubkey_hex)
  end

  def poll(account)
    post @polls.fetch(account.id)
    JSON.parse(response.body)
  end
end
