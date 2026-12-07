# frozen_string_literal: true

module Trust
  # "How many of the people we follow also follow this author?"
  #
  # Asked for a whole batch of authors in one relay query per chunk
  # (`kinds:[3], authors:<our follows>, #p:<candidates>`), so a page of
  # interactions costs a handful of REQs, not one per stranger. Only contact
  # lists that match come back: a batch of spammers is nearly free.
  #
  # Scores are cached per user and author. Messaging::SenderClassifier reads the
  # same cache, so a stranger vouched for in Interactions also reaches the DM
  # inbox without a second lookup.
  class WebOfTrust
    POSITIVE_TTL = 7.days
    # Shorter: a follow that appears later should promote the author reasonably
    # fast, and a relay outage must not pin someone in Unknown for a week.
    NEGATIVE_TTL = 24.hours
    # Relays reject filters with unbounded `authors`; also bounds how much of a
    # large follow list we ask about.
    AUTHOR_LIMIT = 500
    CANDIDATE_CHUNK = 50

    def self.config = Rails.application.config_for(:emanator)[:trust] || {}
    def self.threshold = (config[:wot_threshold] || 2).to_i
    def self.score_key(user_id, pubkey) = "wot_score_user_#{user_id}_#{pubkey.to_s.downcase}"

    # Cache-only read for one author; nil when never scored (or expired).
    def self.cached_score(user, pubkey)
      Rails.cache.read(score_key(user.id, pubkey))
    end

    def self.vouched?(user, pubkey)
      score = cached_score(user, pubkey)
      !score.nil? && score >= threshold
    end

    def initialize(user, circle: Circle.new(user))
      @user = user
      @circle = circle
    end

    # Cache-only read for many authors: { pubkey => score } for the scored ones.
    def cached_scores(pubkeys)
      pubkeys = Array(pubkeys).compact.uniq
      return {} if pubkeys.empty?

      keys = pubkeys.index_by { |pk| self.class.score_key(@user.id, pk) }
      Rails.cache.read_multi(*keys.keys).each_with_object({}) do |(key, score), out|
        out[keys[key]] = score
      end
    end

    # Scores the authors that have no cached score yet. Returns the number of
    # authors scored; stops quietly when the hourly query budget runs out.
    def score!(pubkeys)
      pending = Array(pubkeys).compact.uniq - cached_scores(pubkeys).keys
      return 0 if pending.empty?

      pool = @circle.follow_pool(AUTHOR_LIMIT)
      if pool.empty?
        # Nobody to ask: everyone is a stranger, and that is an answer.
        pending.each { |pk| write(pk, 0) }
        return pending.size
      end

      scored = 0
      pending.each_slice(CANDIDATE_CHUNK) do |chunk|
        unless budget_available?
          Rails.logger.info("WoT query budget exhausted for user #{@user.id}; #{pending.size - scored} authors left unscored")
          break
        end

        counts = query(chunk, pool)
        break if counts.nil?

        chunk.each { |pk| write(pk, counts[pk]) }
        scored += chunk.size
      end
      scored
    end

    private

    # nil when the lookup raises, so the authors stay unscored and are retried
    # instead of being cached as "nobody follows them". (A single relay failing
    # is absorbed by the fan-out; the others still answer.)
    def query(chunk, pool)
      wanted = chunk.to_set
      lists = fetcher.fetch_contact_lists_following(chunk, authors: pool)
      counts = Hash.new(0)
      lists.each do |event|
        followed = (event["tags"] || []).filter_map { |tag| tag[1] if tag[0] == "p" && wanted.include?(tag[1]) }
        followed.uniq.each { |pk| counts[pk] += 1 }
      end
      counts
    rescue StandardError => e
      Rails.logger.warn("WoT batch lookup failed for user #{@user.id}: #{e.class}: #{e.message}")
      nil
    end

    def write(pubkey, score)
      ttl = score >= self.class.threshold ? POSITIVE_TTL : NEGATIVE_TTL
      Rails.cache.write(self.class.score_key(@user.id, pubkey), score, expires_in: ttl)
    end

    # purplepag.es and friends carry contact lists far more completely than the
    # general relays.
    def fetcher
      @fetcher ||= begin
        indexers = Rails.application.config_for(:emanator).dig(:nostr, :dm_indexer_relays) || []
        Nostr::EventFetcher.new(additional_relays: indexers)
      end
    end

    def budget_available?
      limit = (self.class.config[:wot_queries_per_hour] || 30).to_i
      key = "wot_query_budget_user_#{@user.id}_#{Time.current.strftime('%Y%m%d%H')}"
      used = Rails.cache.increment(key, 1, expires_in: 1.hour, initial: 0) || 1
      used <= limit
    end
  end
end
