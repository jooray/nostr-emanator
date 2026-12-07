# frozen_string_literal: true

module Trust
  # Labels each interaction's author, cheapest evidence first:
  #
  #   own account → followed by any of our identities → allowlisted ("Not
  #   spam") → already engaged with (replied, followed, DM accepted) →
  #   web-of-trust score at or above the threshold.
  #
  # Anything else is a stranger: "unknown" when scored below the threshold,
  # "checking" while no score is cached. Both land in the collapsed Unknown
  # section — the failure mode is "a new person is one tap away", never "spam
  # in the main list". Muting is handled before this, as before.
  #
  # Read-only and relay-free: scoring happens in the background
  # (FetchInteractionsJob, ScoreInteractionAuthorsJob) and lands in the cache.
  class InteractionClassifier
    TRUSTED = "trusted"
    UNKNOWN = "unknown"
    CHECKING = "checking"

    Verdict = Data.define(:level, :reason, :wot_score) do
      def trusted? = level == TRUSTED
      def checking? = level == CHECKING
    end

    attr_reader :circle

    def initialize(user, circle: Circle.new(user))
      @user = user
      @circle = circle
      @wot = WebOfTrust.new(user, circle: circle)
    end

    # { pubkey => Verdict } for every author, with one cache round-trip for the
    # web-of-trust scores of those not already trusted locally.
    def classify(pubkeys)
      pubkeys = Array(pubkeys).compact.uniq
      local = pubkeys.index_with { |pk| local_reason(pk) }
      strangers = local.select { |_pk, reason| reason.nil? }.keys
      scores = @wot.cached_scores(strangers)
      threshold = WebOfTrust.threshold

      local.to_h do |pk, reason|
        verdict =
          if reason
            Verdict.new(level: TRUSTED, reason: reason, wot_score: nil)
          elsif !scores.key?(pk)
            Verdict.new(level: CHECKING, reason: nil, wot_score: nil)
          elsif scores[pk] >= threshold
            Verdict.new(level: TRUSTED, reason: "wot", wot_score: scores[pk])
          else
            Verdict.new(level: UNKNOWN, reason: nil, wot_score: scores[pk])
          end
        [ pk, verdict ]
      end
    end

    # Authors that still need a web-of-trust score.
    def pending(pubkeys)
      classify(pubkeys).select { |_pk, verdict| verdict.checking? }.keys
    end

    private

    def local_reason(pubkey)
      return "own" if @circle.own?(pubkey)
      return "follow" if @circle.follows?(pubkey)
      return "allowlisted" if @circle.allowlisted?(pubkey)
      "engaged" if @circle.engaged?(pubkey)
    end
  end
end
