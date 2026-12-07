# frozen_string_literal: true

module Api
  module V1
    # Replies, mentions, quotes and reactions to every account, read from the
    # same cache the web Interactions page reads — never a relay call in the
    # request. `refreshing` says a background refresh is under way.
    #
    # Trusted interactions come first, then strangers (`trust.level` "unknown"
    # or "checking"), which the app shows in a collapsed Unknown section.
    class InteractionsController < BaseController
      def index
        accounts = current_user.accounts.order(:created_at).to_a
        events = InteractionsCache.read_events(current_user)
        interactions =
          if events.present?
            Nostr::InteractionsFetcher.new.render_from_cached_events(events, accounts, current_user)
          else
            []
          end
        if interactions.any? { |i| i[:trust] == Trust::InteractionClassifier::CHECKING }
          CacheRefreshDispatcher.refresh_trust_scores(current_user)
        end

        render json: {
          interactions: interactions.map { |i| serializer.interaction(i) },
          refreshing: InteractionsCache.events_stale?(current_user),
          loaded: events.present?,
          wot_threshold: Trust::WebOfTrust.threshold
        }
      end

      # "Not spam" — the same local allowlist as the web.
      def trust
        if current_user.trust_pubkey!(params[:pubkey])
          FetchInteractionsJob.rebroadcast(current_user)
          head :no_content
        else
          render_error(I18n.t("api.errors.invalid_pubkey"), code: "invalid_pubkey")
        end
      end
    end
  end
end
