# frozen_string_literal: true

class AccountsController < ApplicationController
  # How many more times the account page may ask for a profile-less header
  # (see #profile_header and profile_settle_controller.js).
  SETTLE_ATTEMPTS_CAP = 20

  before_action :set_account, only: [ :show, :edit, :update, :destroy, :refresh_profile, :refresh_relays, :re_pair, :re_pair_poll, :settings, :recent_events, :recent_interactions, :profile, :update_profile, :profile_status, :profile_header ]

  # L1: generate_connect_uri creates a NostrAuthSession and a subscription on
  # the supervisor's shared relay sockets; cap how often a user can mint new
  # pairing sessions (self-heals after the 5-min TTL either way, but no
  # reason to allow unbounded churn from a stuck client or a script).
  rate_limit to: 10, within: 1.minute, only: [ :new, :re_pair ],
             by: -> { current_user&.id || request.remote_ip }, with: :pairing_rate_limited

  def index
    @accounts = current_user.accounts.order(:created_at)
    # M16: avoid an `account.posts.count` query per card in the view.
    @post_counts = Post.where(account_id: @accounts.map(&:id)).group(:account_id).count
  end

  def show
    # Page renders instantly; events and interactions load via Turbo Frames
    @scheduled_posts = @account.posts.upcoming.includes(:reposts)
    @drafts = @account.posts.draft.order(updated_at: :desc)
  end

  def settings
  end

  def recent_events
    @recent_events = fetch_recent_events
    # "Boost as…" / "Quote as…" under each note.
    @share_accounts = current_user.accounts.order(Arel.sql("LOWER(COALESCE(display_name, username, npub))")).to_a
    @boosters = @share_accounts.select { |a| a.id != @account.id && a.has_signer? }
    render layout: false
  end

  def recent_interactions
    @interactions = fetch_recent_interactions
    render layout: false
  end

  # The identity strip alone, for the settle poll that runs while a freshly
  # paired account's kind-0 profile is still being fetched (H11: the page no
  # longer blocks on that fetch). Rendered without a layout, like the other
  # fragments this page loads.
  def profile_header
    # A browser-cached copy would keep answering with the header the poll is
    # trying to replace.
    response.headers["Cache-Control"] = "no-store"
    render partial: "accounts/profile_header",
           locals: { account: @account, settle_attempts: remaining_settle_attempts },
           layout: false
  end

  def new
    return redirect_to(accounts_path, alert: account_limit_message) unless Billing.can_add_account?(current_user)

    @account = current_user.accounts.build

    # Reuse an in-progress pairing session (e.g. a second tab, or a reload of
    # this same tab) instead of consuming it — killing an active session out
    # from under a QR the user already scanned in another tab strands that
    # tab's poller forever (L28).
    existing_session = pending_pairing_session
    if existing_session
      Nip46SupervisorJob.ensure_running
      @connect_data = Accounts::Pairing.connect_data(existing_session)
    else
      @connect_data = Accounts::Pairing.start(current_user)
      return pairing_rate_limited unless @connect_data

      session[:account_pairing_session_id] = @connect_data[:session_id]
    end

    @qr_code = RQRCode::QRCode.new(@connect_data[:uri])
  end

  def create
    result = Accounts::Pairing.new(current_user, session[:account_pairing_session_id]).complete_new

    case result.status
    when :paired
      session.delete(:account_pairing_session_id)
      redirect_to result.account, notice: t("accounts.paired_notice")
    when :over_limit
      redirect_to accounts_path, alert: result.error
    when :failed
      redirect_to new_account_path, alert: result.error
    else
      redirect_to new_account_path, alert: t("accounts.create.session_expired")
    end
  end

  def edit
  end

  def update
    if @account.update(account_params)
      redirect_to @account, notice: t(".updated")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @account.destroy
    redirect_to accounts_path, notice: t(".removed")
  end

  # Nostr profile (kind 0) editor. Amber has no profile editor of its own, so
  # this is the only place a paired account's published profile can be changed.
  def profile
    @profile = current_profile_fields
    @pending_update = @account.profile_updates.order(:created_at).last
  end

  def update_profile
    unless @account.profile_editing_capable?
      redirect_to profile_account_path(@account),
                  alert: t(".needs_re_pair")
      return
    end

    ProfileUpdate.sweep_stale!

    update = @account.profile_updates.create!(
      user: current_user,
      edits: profile_edit_params,
      status: "pending"
    )
    PublishProfileJob.perform_later(update.id)

    render json: { ok: true, id: update.id, poll_url: profile_status_account_path(@account, update_id: update.id) }
  end

  # Polled by the editor while the user approves in their signer.
  def profile_status
    update = @account.profile_updates.find_by(id: params[:update_id])
    return render json: { status: "failed", error: t(".gone") } unless update

    render json: {
      status: update.display_status,
      step: update.step,
      error: update.display_error
    }
  end

  def refresh_profile
    # H11/M22: this used to fetch inline (blocking the request for seconds)
    # and always claimed success regardless of outcome. Now it's honest —
    # the job runs in the background and the message says exactly that.
    FetchAccountProfileJob.perform_later(@account.id)
    redirect_to settings_account_path(@account), notice: t(".notice")
  end

  def refresh_relays
    FetchRelayListJob.perform_later(@account.id)
    redirect_to settings_account_path(@account), notice: t(".notice")
  end

  def re_pair
    # ?reason=messaging swaps the copy for the NIP-17 permission grant, which
    # needs two extra steps the normal re-pair does not (see the view).
    @messaging_repair = params[:reason] == "messaging"
    # Every page load is its own pairing session, named in that page's poll URL
    # and not in the cookie. With one cookie slot, a second tab (or Turbo
    # prefetching the link) closed the session behind a QR that was still on
    # screen: the signer said yes and its answer was thrown away. Sessions
    # nobody answers expire by themselves after five minutes.
    @connect_data = Accounts::Pairing.start(current_user, @account)
    return pairing_rate_limited unless @connect_data

    @pairing_token = Accounts::Pairing.token_for(current_user, @account, @connect_data[:session_id])
    @qr_code = RQRCode::QRCode.new(@connect_data[:uri])
  end

  def re_pair_poll
    session_id = Accounts::Pairing.session_id_from(params[:token], current_user, @account)
    result = Accounts::Pairing.new(current_user, session_id).complete_re_pair(@account)
    # Every outcome answers in JSON: an HTML error page here used to reach the
    # poller, which then tried to JSON.parse it — so the real reason never
    # reached the user and the poll just spun. No active session left under
    # this id means it expired — say so explicitly so the poller stops (H9).
    case result.status
    when :paired
      render json: { paired: true, redirect_url: account_path(@account) }
    when :expired
      render json: { paired: false, expired: true }
    when :pending
      render json: { paired: false, auth_url: result.auth_url }
    else
      render json: { paired: false, error: result.error }
    end
  end

  def pair_poll
    session_id = session[:account_pairing_session_id]
    return render json: { paired: false, error: t("accounts.no_pending_session") } if session_id.blank?

    auth_session = NostrAuthSession.active.find_by(session_id: session_id)
    # No active session left under this id means it expired (or was consumed/
    # never existed) — say so explicitly so the poller stops instead of
    # spinning on {paired:false} forever (H9).
    if auth_session.nil?
      render json: { paired: false, expired: true }
    elsif auth_session.authenticated?
      render json: { paired: true, pubkey: auth_session.authenticated_user_pubkey }
    else
      render json: { paired: false, auth_url: auth_session.auth_url }
    end
  end

  private

  def account_limit_message
    t("billing.account_limit", limit: Billing::FREE_ACCOUNT_LIMIT)
  end

  # Only the fields the editor offers. Everything else already in the published
  # profile is preserved by ProfilePublisherService#merge_content — this list
  # governs what we are willing to *change*, not what the profile may contain.
  def profile_edit_params
    params.require(:profile)
          .permit(*Nostr::ProfilePublisherService::EDITABLE_FIELDS)
          .to_h
  end

  # Read the live profile so the form starts from what is actually published,
  # not from our four cached columns — editing from the cache and publishing
  # would drop every field we do not model.
  def current_profile_fields
    event = Nostr::ProfileFetcher.new.fetch_raw_event(@account.pubkey_hex)
    return {} unless event

    parsed = JSON.parse(event["content"].to_s)
    parsed.is_a?(Hash) ? parsed : {}
  rescue JSON::ParserError, StandardError => e
    Rails.logger.warn("Could not read profile for account #{@account.id}: #{e.class} - #{e.message}")
    {}
  end

  def set_account
    @account = current_user.accounts.find(params[:id])
  end

  def account_params
    params.require(:account).permit(:display_name, :username, :about, :picture_url, :personality, :blossom_server)
  end

  def pending_pairing_session
    NostrAuthSession.active.find_by(session_id: session[:account_pairing_session_id])
  end

  # How many more times the account page may ask for a profile-less header.
  # FetchAccountProfileJob queries the relays one after another with a 5 s
  # timeout each, so ~20 s covers a profile that only the last relay has; after
  # that the header settles on "Unnamed account" and the Refresh Profile button
  # is the way back. The count travels in the URL and comes back down through
  # the partial, which is what makes the poll terminate — see
  # profile_settle_controller.js.
  def remaining_settle_attempts
    params[:attempts].to_i.clamp(0, SETTLE_ATTEMPTS_CAP)
  end

  def pairing_rate_limited
    redirect_to accounts_path, alert: t("accounts.pairing_rate_limited")
  end

  def fetch_recent_interactions
    Nostr::InteractionsFetcher.new.recent_for_account(@account, current_user)
  rescue StandardError => e
    Rails.logger.warn("Failed to fetch interactions for account #{@account.id}: #{e.message}")
    []
  end

  def fetch_recent_events
    Rails.cache.fetch("account_events_#{@account.id}", expires_in: 5.minutes) do
      fetcher = Nostr::EventFetcher.new
      fetcher.fetch(@account.pubkey_hex, kinds: [ 1 ], limit: 20, since: 30.days.ago)
    end
  end
end
