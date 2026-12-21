# frozen_string_literal: true

# H11: mirrors FetchRelayListJob but for the kind-0 profile. Pairing
# completion and the "Refresh Profile" button used to fetch this inline
# (accounts_controller.rb), blocking the request for up to ~20s on a relay
# round-trip. Now both just enqueue this and redirect immediately; the account
# page picks up the new display name/picture on its next load — or, for someone
# already looking at it, when this broadcasts the header in place.
class FetchAccountProfileJob < ApplicationJob
  queue_as :default

  def perform(account_id)
    account = Account.find_by(id: account_id)
    return unless account

    profile = Nostr::ProfileFetcher.new.fetch(account.pubkey_hex)
    return unless profile

    account.update(
      display_name: profile[:display_name],
      username: profile[:username],
      about: profile[:about],
      picture_url: profile[:picture]
    )

    broadcast_profile(account)
  end

  private

  # Replace the identity strip on any open account page. The translated strings
  # in it are the viewer's, so render them in the owner's language, exactly like
  # the publish jobs do. A cable hiccup must never fail the fetch: the columns
  # are already saved, and the next page load shows them regardless.
  def broadcast_profile(account)
    account.user.with_locale do
      Turbo::StreamsChannel.broadcast_replace_to(
        account,
        target: ActionView::RecordIdentifier.dom_id(account, :profile_header),
        partial: "accounts/profile_header",
        locals: { account: account }
      )
    end
  rescue StandardError => e
    Rails.logger.warn("Could not broadcast profile for account #{account.id}: #{e.class} - #{e.message}")
  end
end
