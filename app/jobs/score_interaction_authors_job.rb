# frozen_string_literal: true

# Scores the web of trust for interaction authors that have no cached score yet
# (new strangers, or scores that expired since the last relay fetch), then
# re-renders the open Interactions page so they move to the right section.
#
# Dispatched from the render path when it sees "checking" authors; the relay
# fetch itself (FetchInteractionsJob) scores inline and does not need this.
class ScoreInteractionAuthorsJob < ApplicationJob
  queue_as :default

  def perform(user_id)
    user = User.find_by(id: user_id)
    return unless user

    events = InteractionsCache.read_events(user)
    return if events.blank?

    scored = Trust::WebOfTrust.new(user).score!(Nostr::InteractionsFetcher.unscored_authors(events, user))
    FetchInteractionsJob.rebroadcast(user) if scored.positive?
  ensure
    InteractionsCache.release_inflight(:trust, "user_#{user_id}")
  end
end
