# frozen_string_literal: true

require_relative "../test_helper"
require_relative "job_test_helper"

# Rebuilding kind-4 history from relays.
#
# The distinction under test is that an imported row is *history*, not a send.
# The per-message `legacy_downgrade_acked_at` belongs to the consent flow that
# publishes a message, and nothing in an import ever publishes. Held to it,
# every outbound event was rejected — and because the rejection raised out of
# the event loop, the whole run aborted. That is how an account ends up with no
# legacy history at all while every five-minute poll retries the same events.
class ImportLegacyDmsJobTest < ActiveSupport::TestCase
  include NostrTestHelper
  include JobTestHelper
  include CacheHelper

  def setup
    @account = messaging_account
    @peer = keypair.first
  end

  def test_an_outbound_legacy_message_imports_without_a_consent_acknowledgement
    outbound = kind4_event(pubkey: @account.pubkey_hex, peer: @peer)

    import_with(inbound: [], outbound: [ outbound ])

    message = Message.find_by(rumor_id: outbound["id"])
    assert message, "an outbound kind-4 event must be stored, not rejected"
    assert message.outbound?
    assert message.legacy?
    assert_nil message.legacy_downgrade_acked_at,
               "imported history carries no consent ack and must not need one"
  end

  def test_both_directions_land_in_one_run
    inbound = kind4_event(pubkey: @peer, peer: @account.pubkey_hex)
    outbound = kind4_event(pubkey: @account.pubkey_hex, peer: @peer)

    import_with(inbound: [ inbound ], outbound: [ outbound ])

    assert_equal 2, Message.where(kind: Message::LEGACY_KIND).count
  end

  # One unacceptable event must not cost the rest of the history: this used to
  # raise straight out of the loop into #perform's rescue, so nothing after it
  # was reached and the next poll began from the same place.
  def test_a_rejected_event_does_not_abort_the_rest_of_the_history
    poison = kind4_event(pubkey: @account.pubkey_hex, peer: @peer, content: "ciphertext-poison")
    good = kind4_event(pubkey: @peer, peer: @account.pubkey_hex)

    import_with(inbound: [ good ], outbound: [ poison ], poison: true)

    assert Message.find_by(rumor_id: good["id"]), "the other events must still import"
    assert_nil Message.find_by(rumor_id: poison["id"]), "the rejected event must not be stored"
  end

  # The import runs after every poll. An event the signer never answers used to
  # be sent to it again each time.
  def test_an_event_the_signer_does_not_answer_is_not_asked_for_on_every_poll
    asked = []
    event = kind4_event(pubkey: @peer, peer: @account.pubkey_hex)
    refuse = lambda do |method, params|
      next "pong" if method == "ping"

      asked << params
      raise Nostr::Nip46Rpc::TimeoutError, "no answer"
    end

    2.times { import_with(inbound: [ event ], outbound: [], signer: refuse) }
    assert_equal 1, asked.size

    travel 61.minutes do
      2.times { import_with(inbound: [ event ], outbound: [], signer: refuse) }
      assert_equal 2, asked.size, "it is tried again after an hour"
    end

    travel 130.minutes do
      import_with(inbound: [ event ], outbound: [], signer: refuse)
      assert_equal 2, asked.size, "the second wait is longer than the first"
    end
  end

  # A phone that was off for a day must not leave its messages waiting for days.
  def test_a_signer_that_is_away_stops_the_run_and_costs_the_events_nothing
    asked = []
    events = 3.times.map { kind4_event(pubkey: @peer, peer: @account.pubkey_hex) }
    away = ->(method, _) { asked << method; raise Nostr::Nip46Rpc::TimeoutError, "no answer" }

    2.times { import_with(inbound: events, outbound: [], signer: away) }
    assert_equal %w[nip04_decrypt ping], asked, "one message and one ping, then rest"

    travel 16.minutes do
      import_with(inbound: events, outbound: [])
      assert_equal 3, Message.where(kind: Message::LEGACY_KIND).count
    end
  end

  # Some signers decrypt but never answer a ping. The newest message they will not
  # decrypt must not keep every older one from importing.
  def test_a_signer_that_ignores_pings_still_gets_past_an_unanswerable_message
    now = Time.current.to_i
    stuck = 2.times.map { |i| kind4_event(pubkey: @peer, peer: @account.pubkey_hex, content: "stuck", created_at: now - i) }
    older = kind4_event(pubkey: @peer, peer: @account.pubkey_hex, created_at: now - 100)
    asked = []
    signer = lambda do |method, params|
      raise Nostr::Nip46Rpc::TimeoutError, "no answer" if method == "ping"

      asked << params[1]
      raise Nostr::Nip46Rpc::TimeoutError, "no answer" if params[1] == "stuck"

      "decrypted text"
    end

    3.times do |run|
      travel((run * 16).minutes) { import_with(inbound: stuck + [ older ], outbound: [], signer: signer) }
    end
    assert Message.find_by(rumor_id: older["id"]), "the older message must import"

    # Both messages keep falling silent, so they are asked for ever less often.
    asked.clear
    (4..15).each do |run|
      travel((run * 16).minutes) { import_with(inbound: stuck + [ older ], outbound: [], signer: signer) }
    end
    assert_operator asked.size, :<=, 6, "12 runs over three hours must not ask 12 times"
  end

  # A signer known to answer pings is simply off when it does not, however long.
  def test_a_phone_that_was_off_for_hours_gets_its_messages_soon_after_it_returns
    import_with(inbound: [ kind4_event(pubkey: @peer, peer: @account.pubkey_hex) ], outbound: [])
    waiting = kind4_event(pubkey: @peer, peer: @account.pubkey_hex)
    off = ->(*) { raise Nostr::Nip46Rpc::TimeoutError, "no answer" }

    30.times { |run| travel((run * 16).minutes) { import_with(inbound: [ waiting ], outbound: [], signer: off) } }

    travel((30 * 16).minutes) { import_with(inbound: [ waiting ], outbound: []) }
    assert Message.find_by(rumor_id: waiting["id"])
  end

  def test_a_signer_that_ignores_pings_is_pinged_once_a_run
    events = 4.times.map { kind4_event(pubkey: @peer, peer: @account.pubkey_hex) }
    pings = 0
    signer = lambda do |method, _|
      next "decrypted text" unless method == "ping"

      pings += 1
      raise Nostr::Nip46Rpc::TimeoutError, "no answer"
    end

    import_with(inbound: events, outbound: [], signer: signer)

    assert_equal 4, Message.where(kind: Message::LEGACY_KIND).count
    assert_equal 1, pings
  end

  def test_ignored_prompts_end_the_run_after_a_few
    events = 10.times.map { kind4_event(pubkey: @peer, peer: @account.pubkey_hex) }
    asked = 0
    ignored = lambda do |method, _|
      next "pong" if method == "ping"

      asked += 1
      raise Nostr::Nip46Rpc::TimeoutError, "no answer"
    end

    2.times { import_with(inbound: events, outbound: [], signer: ignored) }
    assert_equal ImportLegacyDmsJob::MAX_SILENT_IN_A_ROW, asked
  end

  def test_a_message_the_database_refuses_does_not_abort_the_rest
    poison = kind4_event(pubkey: @peer, peer: @account.pubkey_hex, content: "ciphertext-poison")
    good = kind4_event(pubkey: @peer, peer: @account.pubkey_hex, created_at: Time.current.to_i - 10)

    import_with(inbound: [ poison, good ], outbound: [], poison: ActiveRecord::ValueTooLong.new("too long"))

    assert Message.find_by(rumor_id: good["id"])
  end

  def test_a_long_silence_never_postpones_a_message_by_more_than_a_day
    event = kind4_event(pubkey: @peer, peer: @account.pubkey_hex)
    refuse = ->(*) { raise Nostr::Nip46Rpc::SignerError, "refused" }

    12.times { |day| travel((day * 25).hours) { import_with(inbound: [ event ], outbound: [], signer: refuse) } }

    travel((12 * 25).hours) { import_with(inbound: [ event ], outbound: []) }
    assert Message.find_by(rumor_id: event["id"])
  end

  def test_pairing_again_clears_the_waits
    refused = kind4_event(pubkey: @peer, peer: @account.pubkey_hex)
    import_with(inbound: [ refused ], outbound: [], signer: ->(*) { raise Nostr::Nip46Rpc::SignerError, "refused" })
    import_with(inbound: [ refused ], outbound: [], signer: ->(*) { flunk "still waiting" })
    pair_again
    import_with(inbound: [ refused ], outbound: [])
    assert Message.find_by(rumor_id: refused["id"]), "a refused message is asked for again"

    silent = kind4_event(pubkey: @peer, peer: @account.pubkey_hex)
    import_with(inbound: [ silent ], outbound: [], signer: ->(*) { raise Nostr::Nip46Rpc::TimeoutError, "no answer" })
    pair_again
    import_with(inbound: [ silent ], outbound: [])
    assert Message.find_by(rumor_id: silent["id"]), "the rest after a silent signer ends too"
  end

  # Relays turned the request away, but the signer answers other requests: it is
  # this message (too large, say), not the signer.
  def test_a_message_every_relay_rejects_is_postponed_and_the_rest_imports
    now = Time.current.to_i
    large = kind4_event(pubkey: @peer, peer: @account.pubkey_hex, content: "large", created_at: now)
    small = kind4_event(pubkey: @peer, peer: @account.pubkey_hex, created_at: now - 10)
    asked = []
    signer = lambda do |method, params|
      next "pong" if method == "ping"

      asked << params[1]
      raise Nostr::Nip46Rpc::RelayRejected, "too large" if params[1] == "large"

      "decrypted text"
    end

    2.times { import_with(inbound: [ large, small ], outbound: [], signer: signer) }

    assert Message.find_by(rumor_id: small["id"])
    assert_equal 1, asked.count("large")
  end

  def test_a_run_that_did_not_get_the_lock_leaves_it_alone
    assert InteractionsCache.claim_inflight(:legacy_dm_import, @account.id)

    import_with(inbound: [ kind4_event(pubkey: @peer, peer: @account.pubkey_hex) ], outbound: [])

    assert_equal 0, Message.where(kind: Message::LEGACY_KIND).count
    refute InteractionsCache.claim_inflight(:legacy_dm_import, @account.id), "the other run still holds it"
  end

  def test_the_lock_outlasts_a_long_run_and_is_released_after_it
    events = 4.times.map { kind4_event(pubkey: @peer, peer: @account.pubkey_hex) }
    held = []
    slow = lambda do |method, _|
      next "pong" if method == "ping"

      travel 100.seconds
      held << !InteractionsCache.claim_inflight(:legacy_dm_import, @account.id)
      "decrypted text"
    end

    import_with(inbound: events, outbound: [], signer: slow)

    assert_equal [ true ] * 4, held
    assert InteractionsCache.claim_inflight(:legacy_dm_import, @account.id), "a finished run lets go"
  ensure
    travel_back
  end

  def test_a_lost_connection_does_not_postpone_the_event
    event = kind4_event(pubkey: @peer, peer: @account.pubkey_hex)

    import_with(inbound: [ event ], outbound: [], signer: ->(*) { raise Nostr::Nip46Rpc::Disconnected, "gone" })
    import_with(inbound: [ event ], outbound: [])

    assert Message.find_by(rumor_id: event["id"])
  end

  private

  # What Account#apply_signer changes: every pairing brings its own app key.
  def pair_again
    pair = ::Nostr::Keygen.new.generate_key_pair
    @account.update!(app_pubkey: pair.public_key.to_s, app_privkey: pair.private_key.to_s)
  end

  # Stubs the relay fetch and the signer. With `poison:`, any event whose
  # plaintext decrypts to "poison" raises exactly as a validation failure would.
  def import_with(inbound:, outbound:, poison: false, signer: nil)
    fetcher = Object.new
    fetcher.define_singleton_method(:fetch_events) do |filter|
      filter.key?("authors") ? outbound : inbound
    end

    rpc = Object.new
    rpc.define_singleton_method(:call) do |method, params, **_options|
      next signer.call(method, params) if signer

      params[1].to_s.include?("poison") ? "poison" : "decrypted text"
    end

    run = lambda do
      ImportLegacyDmsJob.perform_now(@account.id)
    end

    stub_class_method(Nostr::EventFetcher, :new, ->(**_k) { fetcher }) do
      stub_class_method(Nostr::Nip46Rpc, :open, ->(_acct, **_o, &blk) { blk.call(rpc) }) do
        with_poison_ingestor(poison, &run)
      end
    end
  end

  def with_poison_ingestor(poison, &block)
    return yield unless poison

    error = poison == true ? ActiveRecord::RecordInvalid.new(Message.new) : poison

    real = Messaging::MessageIngestor.new(@account)
    wrapper = Object.new
    wrapper.define_singleton_method(:ingest) do |parsed, **opts|
      raise error if parsed.content == "poison"

      real.ingest(parsed, **opts)
    end

    stub_class_method(Messaging::MessageIngestor, :new, ->(_acct) { wrapper }, &block)
  end

  def kind4_event(pubkey:, peer:, content: "ciphertext", created_at: Time.current.to_i)
    {
      "id" => SecureRandom.hex(32),
      "pubkey" => pubkey,
      "created_at" => created_at,
      "kind" => Message::LEGACY_KIND,
      "content" => content,
      "tags" => [ [ "p", peer ] ]
    }
  end

  def messaging_account
    account = build_account(signer: false)
    pair = ::Nostr::Keygen.new.generate_key_pair
    account.update!(
      signer_pubkey: SecureRandom.hex(32), app_pubkey: pair.public_key.to_s,
      app_privkey: pair.private_key.to_s, messaging_enabled: true,
      dm_perms_version: Nostr::AuthService::PERMISSIONS_VERSION
    )
    account
  end
end
