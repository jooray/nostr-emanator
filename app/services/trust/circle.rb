# frozen_string_literal: true

module Trust
  # Everything we already know about a user's social circle without asking a
  # relay: their own identities, who any of them follow, who they muted, who
  # they marked "Not spam", and who they have already engaged with.
  #
  # One instance per render. Every reader is a cache or a single query, memoised.
  class Circle
    attr_reader :user

    def initialize(user)
      @user = user
    end

    def own?(pubkey) = own_pubkeys.include?(normalize(pubkey))
    def muted?(pubkey) = muted.include?(pubkey.to_s)
    def follows?(pubkey) = follows.include?(pubkey.to_s)
    def allowlisted?(pubkey) = allowlisted.include?(normalize(pubkey))
    def engaged?(pubkey) = engaged.include?(normalize(pubkey))

    # Login identity first, then accounts by age: deterministic, so truncating
    # the pool is stable and the web-of-trust answers stay cacheable.
    def follow_pool(limit)
      @follow_pool ||= {}
      @follow_pool[limit] ||= identity_pubkeys.reduce([]) { |list, pubkey| list | contact_list(pubkey).to_a }.first(limit)
    end

    private

    def identity_pubkeys
      @identity_pubkeys ||= ([ @user.pubkey_hex ] + @user.accounts.order(:created_at).pluck(:pubkey_hex)).compact.uniq
    end

    def own_pubkeys
      @own_pubkeys ||= identity_pubkeys.map(&:downcase).to_set
    end

    def muted
      @muted ||= InteractionsCache.read_muted_pubkeys(@user)
    end

    # Any identity under this login following someone is enough: people keep one
    # main account that follows and manage the rest from it (the same product
    # rule as Messaging::SenderClassifier's sibling follow).
    def follows
      @follows ||= identity_pubkeys.reduce(Set.new) { |set, pubkey| set | contact_list(pubkey) }
    end

    def allowlisted
      @allowlisted ||= @user.trusted_pubkeys.map(&:downcase).to_set
    end

    # People we replied to, followed (even if the follow is still being signed)
    # or accepted into the DM inbox. Having answered someone is a vouch.
    def engaged
      @engaged ||= begin
        account_ids = @user.accounts.pluck(:id)
        replied = Post.where(account_id: account_ids, is_reply: true).where.not(reply_to_pubkey: nil)
          .distinct.pluck(:reply_to_pubkey)
        followed = NostrAction.where(account_id: account_ids, action_type: :follow)
          .where.not(status: :failed).distinct.pluck(:target_pubkey)
        talked = @user.conversations.where(classification: "known").pluck(:participant_pubkeys).flatten
        (replied + followed + talked).compact.map(&:downcase).to_set
      end
    end

    def contact_list(pubkey)
      (@contact_lists ||= {})[pubkey] ||= InteractionsCache.read_contact_list(pubkey)
    end

    def normalize(pubkey) = pubkey.to_s.downcase
  end
end
