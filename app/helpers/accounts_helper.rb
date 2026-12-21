# frozen_string_literal: true

module AccountsHelper
  # Attributes that make a profile-less account header poll for itself, or nil
  # when the poll cannot help: the profile is already cached, or it has run out
  # of attempts (an identity with no kind-0 at all). See
  # profile_settle_controller.js.
  def profile_settle_data(account, attempts)
    return nil if account.profile_known? || attempts.to_i <= 0

    {
      controller: "profile-settle",
      profile_settle_url_value: profile_header_account_path(account),
      profile_settle_attempts_value: attempts.to_i
    }
  end
end
