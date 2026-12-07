# frozen_string_literal: true

require_relative "../../test_helper"
require_relative "../../jobs/job_test_helper"

# Trust::InteractionClassifier, Trust::WebOfTrust and how the Interactions list
# splits on them.
class InteractionTrustTest < ActiveSupport::TestCase
  include JobTestHelper
  include CacheHelper

  def setup
    @account = build_account
    @user = @account.user
    @friend = SecureRandom.hex(32)
    @stranger = SecureRandom.hex(32)
    InteractionsCache.write_contact_list(@account.pubkey_hex, [ @friend ])
  end

  # --- local evidence ------------------------------------------------------------

  def test_followed_authors_are_trusted_without_any_lookup
    no_relays do
      assert_equal "follow", verdict(@friend).reason
      assert verdict(@friend).trusted?
    end
  end

  def test_a_follow_by_the_login_identity_counts_for_every_account
    InteractionsCache.write_contact_list(@user.pubkey_hex, [ @stranger ])
    assert_equal "follow", verdict(@stranger).reason
  end

  def test_someone_we_replied_to_is_trusted
    @account.posts.create!(content: "thanks", is_reply: true, reply_to_pubkey: @stranger, status: :published)
    assert_equal "engaged", verdict(@stranger).reason
  end

  def test_not_spam_allowlists_the_author
    assert @user.trust_pubkey!(@stranger)
    assert_equal "allowlisted", verdict(@stranger).reason
  end

  def test_trust_pubkey_rejects_garbage
    refute @user.trust_pubkey!("npub1nope")
    assert_empty @user.reload.trusted_pubkeys
  end

  # --- web of trust ----------------------------------------------------------------

  def test_an_unscored_stranger_is_checking_and_never_trusted
    assert_equal "checking", verdict(@stranger).level
  end

  def test_two_vouches_trust_a_stranger_one_does_not
    second = SecureRandom.hex(32)
    lone = SecureRandom.hex(32)
    InteractionsCache.write_contact_list(@account.pubkey_hex, [ @friend, second ])

    with_contact_lists([ list(@friend, @stranger, lone), list(second, @stranger) ]) do
      assert_equal 3, Trust::WebOfTrust.new(@user).score!([ @stranger, lone, SecureRandom.hex(32) ])
    end

    assert_equal [ "trusted", "wot", 2 ], verdict(@stranger).to_h.values_at(:level, :reason, :wot_score)
    assert_equal [ "unknown", 1 ], verdict(lone).to_h.values_at(:level, :wot_score)
  end

  def test_scores_are_cached_so_the_second_pass_asks_nothing
    with_contact_lists([]) { Trust::WebOfTrust.new(@user).score!([ @stranger ]) }

    no_relays { assert_equal 0, Trust::WebOfTrust.new(@user).score!([ @stranger ]) }
    assert_equal "unknown", verdict(@stranger).level
  end

  # A failed lookup must leave the author unscored (retried), not cached as
  # "nobody follows them".
  def test_a_failed_lookup_caches_nothing
    fetcher = Object.new
    fetcher.define_singleton_method(:fetch_contact_lists_following) { |*, **| raise "relays down" }
    stub_class_method(Nostr::EventFetcher, :new, ->(*_a, **_k) { fetcher }) do
      assert_equal 0, Trust::WebOfTrust.new(@user).score!([ @stranger ])
    end
    assert_equal "checking", verdict(@stranger).level
  end

  # The DM inbox reads the same scores.
  def test_a_vouched_stranger_reaches_the_dm_inbox_on_the_cache_only_path
    Rails.cache.write(Trust::WebOfTrust.score_key(@user.id, @stranger), 3)
    conversation = @account.conversations.create!(user: @user, participants_key: SecureRandom.hex(32),
      participant_pubkeys: [ @account.pubkey_hex, @stranger ], peer_pubkey: @stranger)

    result = Messaging::SenderClassifier.new(@user, wot: false).classify(conversation)
    assert_equal [ "known", "wot" ], [ result.classification, result.reason ]
  end

  # --- the list ------------------------------------------------------------------

  # A flood of spam must never push a real reply off the page.
  def test_spam_cannot_crowd_trusted_interactions_out_of_the_list
    spam = 80.times.map { |i| note(SecureRandom.hex(32), "airdrop #{i}", at: 1_000 + i) }
    real = note(@friend, "great post", at: 10)

    rendered = Nostr::InteractionsFetcher.new.render_from_cached_events(spam + [ real ], [ @account ], @user, blocking: false)

    assert_equal "trusted", rendered.find { |i| i[:event_id] == real["id"] }[:trust]
    assert_equal 30, rendered.count { |i| i[:trust] == "checking" }
  end

  # Nor may it push a genuine newcomer out of the Unknown section.
  def test_spam_cannot_crowd_a_newcomer_out_of_unknown
    spam = 80.times.map { |i| note(SecureRandom.hex(32), "EntEr your AddreSs to cHeck https://x.cc/#{i}", at: 1_000 + i) }
    newcomer = note(@stranger, "Does this work with Amber?", at: 10)

    rendered = Nostr::InteractionsFetcher.new.render_from_cached_events(spam + [ newcomer ], [ @account ], @user, blocking: false)

    assert(rendered.any? { |i| i[:event_id] == newcomer["id"] && !i[:likely_spam] })
  end

  def test_unscored_authors_skips_trusted_and_muted
    muted = SecureRandom.hex(32)
    InteractionsCache.write_muted_pubkeys(@user, [ muted ])
    events = [ note(@friend, "a"), note(@stranger, "b"), note(muted, "c") ]

    assert_equal [ @stranger ], Nostr::InteractionsFetcher.unscored_authors(events, @user)
  end

  private

  def verdict(pubkey)
    Trust::InteractionClassifier.new(@user).classify([ pubkey ])[pubkey]
  end

  def note(author, content, at: Time.now.to_i)
    { "id" => SecureRandom.hex(32), "pubkey" => author, "kind" => 1, "content" => content, "created_at" => at,
      "tags" => [ [ "p", @account.pubkey_hex ] ] }
  end

  def list(author, *follows)
    { "id" => SecureRandom.hex(32), "pubkey" => author, "kind" => 3, "created_at" => 1,
      "tags" => follows.map { |pk| [ "p", pk ] } }
  end

  def with_contact_lists(events, &block)
    fetcher = Object.new
    fetcher.define_singleton_method(:fetch_contact_lists_following) do |candidates, authors:|
      events.select { |e| authors.include?(e["pubkey"]) && e["tags"].any? { |t| candidates.include?(t[1]) } }
    end
    stub_class_method(Nostr::EventFetcher, :new, ->(*_a, **_k) { fetcher }, &block)
  end

  def no_relays(&block)
    stub_class_method(Nostr::EventFetcher, :new, ->(*_a, **_k) { flunk "no relay lookup expected" }, &block)
  end
end
