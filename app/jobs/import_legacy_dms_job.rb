# frozen_string_literal: true

# Imports legacy NIP-04 (kind 4) DM history for one account.
#
# Opt-in per account, because it is the most signer-intensive thing in the app:
# one nip04_decrypt round-trip per message, and unlike gift wraps there is no
# spam filter in front of it. If the user's signer is not set to remember the
# decrypt permission, this is where the tapping hurts most.
#
# Both directions are fetched — messages TO us and messages FROM us — because a
# kind-4 thread only makes sense with both sides, and our own sent copies exist
# nowhere else.
class ImportLegacyDmsJob < ApplicationJob
  queue_as :messaging
  unique_enqueue key: -> { arguments.first }, ttl: 1.hour, release: :after_perform

  discard_on ActiveRecord::RecordNotFound

  MAX_EVENTS = 1_000
  MAX_AGE = 180.days

  # An event the signer would not decrypt is left alone for this long, doubling
  # with every further failure up to a day, so that a permission granted late in the
  # signer still brings the messages in soon. The import runs after every poll, so without this
  # one unanswered event is sent to the user's signer every few minutes for good.
  RETRY_BASE = 1.hour
  RETRY_MAX = 24.hours

  # The same, when the signer did not answer a ping either. It may just as well be
  # a phone that was off, so these messages come back sooner.
  SILENT_RETRY_MAX = 4.hours

  # How long the whole import rests when the signer is not there at all.
  SIGNER_AWAY = 15.minutes
  PING_TIMEOUT = 15

  # A signer that is there but whose owner ignores the prompts: stop asking after
  # this many, so one account does not fill the phone or hold a worker for hours.
  MAX_SILENT_IN_A_ROW = 3

  # Renewed before every message, so it only has to outlast the slowest one: a
  # decrypt request and a ping that both time out.
  LOCK_TTL = 5.minutes

  class SignerAway < StandardError; end

  def perform(account_id)
    claimed = false
    account = Account.find(account_id)
    return unless account.messaging_capable?
    return unless account.legacy_dm_import?
    return if Rails.cache.exist?(away_key(account))

    claimed = InteractionsCache.claim_inflight(:legacy_dm_import, account.id, ttl: LOCK_TTL)
    return unless claimed

    events = fetch(account)
    return if events.empty?

    sync = DmSyncState.for_account(account)
    sync.progress!(step: account.user.with_locale { I18n.t("messaging.steps.importing_legacy", count: events.size) })
    begin
      import(account, events)
    rescue SignerAway
      Rails.cache.write(away_key(account), true, expires_in: SIGNER_AWAY)
      Rails.logger.info("Legacy DM import for account #{account.id}: signer is not answering, resting")
    end
    sync.finish!
  rescue StandardError => e
    Rails.logger.error("Legacy DM import failed for account #{account_id}: #{e.class} - #{e.message}")
  ensure
    InteractionsCache.release_inflight(:legacy_dm_import, account_id) if claimed
  end

  private

  def fetch(account)
    since = MAX_AGE.ago.to_i
    # Their configured inbox — NIP-65 read relays are where a kind 4 addressed to
    # them is expected to land — plus their write relays for our own sent copies.
    fetcher = Nostr::EventFetcher.new(
      additional_relays: Array(account.read_relays) + Array(account.write_relays)
    )

    inbound = fetcher.fetch_events(
      { "kinds" => [ 4 ], "#p" => [ account.pubkey_hex ], "since" => since, "limit" => MAX_EVENTS }
    )
    outbound = fetcher.fetch_events(
      { "kinds" => [ 4 ], "authors" => [ account.pubkey_hex ], "since" => since, "limit" => MAX_EVENTS }
    )

    (inbound + outbound).uniq { |event| event["id"] }
      .sort_by { |event| -event["created_at"].to_i }
      .first(MAX_EVENTS)
  end

  def import(account, events)
    ingestor = Messaging::MessageIngestor.new(account)
    known = Message.where(account_id: account.id, kind: Message::LEGACY_KIND).pluck(:rumor_id).to_set

    due = events.reject { |event| known.include?(event["id"]) || backing_off?(account, event) }
    return if due.empty?

    @silent_in_a_row = 0
    Nostr::Nip46Rpc.open(account) do |rpc|
      suspects_last(account, due).each do |event|
        InteractionsCache.renew_inflight(:legacy_dm_import, account.id, ttl: LOCK_TTL)
        parsed = decrypt(rpc, account, event)
        next unless parsed

        begin
          ingestor.ingest(parsed, seen_at: Time.at(event["created_at"].to_i).utc, protocol: "nip04")
        rescue ActiveRecord::ActiveRecordError => e
          # One unacceptable event must not cost the rest of the history. This used
          # to raise straight out of the loop into the rescue in #perform, which
          # aborted the entire run — so an account whose first unstored event was
          # rejected never imported anything, and re-fetched and re-decrypted that
          # same event on every poll.
          back_off(account, event)
          Rails.logger.warn("Skipping legacy DM #{event["id"].inspect}: #{e.message}")
        end
      end
    end
  end

  # A kind 4 is a plain signed event, so unlike a gift wrap the counterparty is
  # already public — the only secret is the text. One signer round-trip.
  def decrypt(rpc, account, event)
    peer = counterparty(account, event)
    return nil if peer.blank?

    plaintext = rpc.call("nip04_decrypt", [ peer, event["content"] ])
    @silent_in_a_row = 0
    learn_whether_it_answers_pings(rpc, account)
    if plaintext.blank?
      back_off(account, event)
      return nil
    end

    participants = [ event["pubkey"], peer, account.pubkey_hex ].map(&:downcase).uniq.sort

    Nostr::Nip17::Message.new(
      kind: Message::LEGACY_KIND,
      sender_pubkey: event["pubkey"].downcase,
      content: plaintext,
      participants: participants,
      participants_key: Nostr::Nip17.participants_key(participants),
      subject: nil,
      reply_to_rumor_id: nil,
      quoted_rumor_id: nil,
      rumor_id: event["id"],
      rumor_created_at: event["created_at"],
      seal_created_at: nil,
      tags: Array(event["tags"]),
      file_metadata: nil,
      pubkey_recovered: false,
      rumor_id_recomputed: false
    )
  rescue Nostr::Nip46Rpc::TimeoutError, Nostr::Nip46Rpc::RelayRejected, Nostr::Nip46Rpc::SignerError => e
    # Silence can mean this one message or a phone that is switched off. Only the
    # first is held against the event.
    unless e.is_a?(Nostr::Nip46Rpc::SignerError) || signer_there?(rpc, account)
      suspect(account, event)
      raise SignerAway
    end

    back_off(account, event)
    Rails.logger.warn("Could not decrypt legacy DM #{event["id"].inspect}: #{e.message}")
    @silent_in_a_row = e.is_a?(Nostr::Nip46Rpc::TimeoutError) ? @silent_in_a_row + 1 : 0
    raise SignerAway if @silent_in_a_row >= MAX_SILENT_IN_A_ROW

    nil
  rescue StandardError => e
    Rails.logger.warn("Could not decrypt legacy DM #{event["id"].inspect}: #{e.message}")
    nil
  end

  # NIP-46 ping needs no approval, so it never prompts the user. A refusal is an
  # answer too. Remembered, because once a signer has answered a ping, its silence
  # means that it is off.
  def signer_there?(rpc, account)
    begin
      rpc.call("ping", [], timeout: PING_TIMEOUT)
    rescue Nostr::Nip46Rpc::SignerError
      nil
    end
    Rails.cache.write(pings_key(account), true, expires_in: MAX_AGE)
    true
  rescue Nostr::Nip46Rpc::Error
    false
  end

  # Asked while the signer is demonstrably there, once a run at most: a signer that
  # ignores pings costs the full timeout.
  def learn_whether_it_answers_pings(rpc, account)
    return if @asked_ping

    @asked_ping = true
    signer_there?(rpc, account) unless answers_pings?(account)
  end

  # Some signers decrypt but never answer a ping, and then one message they will
  # not decrypt looks like a phone that is off, on every run. So the message that
  # ended a run goes last in the next one, and if it ends a run again it has to
  # wait. A signer known to answer pings is simply off, and nothing has to wait.
  def suspect(account, event)
    ids = suspects(account)
    if ids.include?(event["id"])
      back_off(account, event, max: SILENT_RETRY_MAX) unless answers_pings?(account)
    else
      Rails.cache.write(suspects_key(account), (ids + [ event["id"] ]).last(MAX_EVENTS), expires_in: MAX_AGE)
    end
  end

  def suspects_last(account, events)
    ids = suspects(account).to_set
    events.partition { |event| ids.exclude?(event["id"]) }.flatten(1)
  end

  def suspects(account) = Rails.cache.read(suspects_key(account)) || []

  # Every pairing brings its own app key, so pairing again starts all of these
  # afresh.
  def pairing(account) = "#{account.id}_#{account.app_pubkey}"

  def answers_pings?(account) = Rails.cache.exist?(pings_key(account))

  def pings_key(account) = "legacy_dm_signer_pings_#{pairing(account)}"

  def suspects_key(account) = "legacy_dm_suspects_#{pairing(account)}"

  def away_key(account) = "legacy_dm_signer_away_#{pairing(account)}"

  def backing_off?(account, event)
    entry = Rails.cache.read(retry_key(account, event))
    entry.present? && entry[:until] > Time.current.to_i
  end

  def back_off(account, event, max: RETRY_MAX)
    key = retry_key(account, event)
    failures = (Rails.cache.read(key)&.fetch(:failures) || 0) + 1
    wait = [ RETRY_BASE * (2**[ failures - 1, 10 ].min), max ].min
    # Outlives the wait, so the next failure knows this was not the first.
    Rails.cache.write(key, { failures: failures, until: wait.from_now.to_i }, expires_in: wait + RETRY_MAX)
  end

  def retry_key(account, event)
    "legacy_dm_retry_#{pairing(account)}_#{event["id"]}"
  end

  # For a message we sent, the peer is the p-tag; for one we received, the author.
  def counterparty(account, event)
    return p_tag(event) if event["pubkey"]&.downcase == account.pubkey_hex.downcase

    event["pubkey"]
  end

  def p_tag(event)
    Array(event["tags"]).find { |tag| tag.is_a?(Array) && tag[0] == "p" }&.at(1)
  end
end
