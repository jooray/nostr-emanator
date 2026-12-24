# frozen_string_literal: true

class User < ApplicationRecord
  attribute :settings, :json, default: -> { {} }

  has_many :accounts, dependent: :destroy
  # Denormalised so the Messages tab can query one inbox across every paired
  # account without joining through accounts on every page load.
  has_many :conversations, dependent: :destroy
  has_many :messages, dependent: :destroy
  has_many :api_tokens, dependent: :destroy
  has_many :blossom_uploads, dependent: :delete_all

  validates :npub, presence: true, uniqueness: true
  validates :pubkey_hex, presence: true, uniqueness: true
  validate :custom_relays_must_be_safe

  def display_name_or_npub
    display_name.presence || username.presence || npub.truncate(20)
  end

  def theme
    settings&.dig("theme") || "system"
  end

  def theme=(value)
    self.settings = (settings || {}).merge("theme" => value)
  end

  def timezone
    settings&.dig("timezone") || "UTC"
  end

  # Interface language. nil means "not chosen": the browser's Accept-Language
  # decides, so a new user is not pinned to English by the first request.
  def locale
    value = settings&.dig("locale")
    value if I18n.available_locales.map(&:to_s).include?(value)
  end

  # For code outside a request (jobs): run in this user's language.
  def with_locale(&block)
    I18n.with_locale(locale || I18n.default_locale, &block)
  end

  def locale=(value)
    value = value.to_s
    value = nil unless I18n.available_locales.map(&:to_s).include?(value)
    self.settings = (settings || {}).merge("locale" => value)
  end

  def timezone=(value)
    self.settings = (settings || {}).merge("timezone" => value)
  end

  # The clock the user reads: "12" (AM/PM) or "24". nil means "not chosen", and
  # then everything looks as it did before the setting existed: the pickers and
  # the times formatted in the browser follow the interface language.
  TIME_FORMATS = %w[12 24].freeze

  def time_format
    value = settings&.dig("time_format")
    value if TIME_FORMATS.include?(value)
  end

  def time_format=(value)
    value = value.to_s
    value = nil unless TIME_FORMATS.include?(value)
    self.settings = (settings || {}).merge("time_format" => value)
  end

  def event_viewer
    settings&.dig("event_viewer") || "njump"
  end

  def event_viewer=(value)
    self.settings = (settings || {}).merge("event_viewer" => value)
  end

  # Off by default: a Nostr client has no business pushing notes to other
  # networks unless the user asked for it. On, the post page offers that
  # network's share next to "Copy text".
  #
  # X has a URL that prefills text; Facebook and LinkedIn do not (only a link,
  # and a note is not a link), so theirs copies the text and opens the site —
  # or, in the app, shares straight into the installed app.
  SHARE_NETWORKS = %w[x facebook linkedin].freeze

  SHARE_NETWORKS.each do |network|
    define_method("#{network}_share?") { settings&.dig("#{network}_share") == true }
    define_method("#{network}_share=") do |value|
      on = ActiveModel::Type::Boolean.new.cast(value)
      self.settings = (settings || {}).merge("#{network}_share" => on)
    end
  end

  # Authors the user marked "Not spam" in Interactions. Local only: nothing is
  # published, it just lifts them out of the unknown pile (and lets their DMs
  # through) without having to follow them.
  TRUSTED_PUBKEYS_LIMIT = 2000

  def trusted_pubkeys
    Array(settings&.dig("trusted_pubkeys"))
  end

  def trust_pubkey!(pubkey)
    pubkey = pubkey.to_s.downcase
    return false unless pubkey.match?(/\A[0-9a-f]{64}\z/)
    return true if trusted_pubkeys.include?(pubkey)

    list = (trusted_pubkeys + [ pubkey ]).last(TRUSTED_PUBKEYS_LIMIT)
    update!(settings: (settings || {}).merge("trusted_pubkeys" => list))
    # A waiting DM request from the same person moves to the inbox too.
    ReclassifyConversationsJob.perform_later(id)
    true
  end

  def custom_relays
    settings&.dig("custom_relays") || []
  end

  # H4: these URLs are opened by the server on every publish, so a scheme
  # prefix check is not enough — each one goes through Security::UrlGuard
  # (wss:// only in production, public addresses only). Unsafe entries are not
  # stored and are reported back to the user as a validation error.
  def custom_relays=(value)
    relays = value.is_a?(Array) ? value : value.to_s.split("\n")
    relays = relays.map { |r| r.to_s.strip }.reject(&:blank?)
    safe, @rejected_custom_relays = relays.partition { |r| Security::UrlGuard.safe_relay?(r) }
    self.settings = (settings || {}).merge("custom_relays" => safe)
  end

  private

  def custom_relays_must_be_safe
    Array(@rejected_custom_relays).each do |relay|
      errors.add(:custom_relays, :unsafe_relay, relay: relay)
    end
  end
end
