# frozen_string_literal: true

# Keep the Solid Cable listener alive across database outages.
#
# Each Puma process has one `solid_cable_listener` thread that polls
# solid_cable_messages and pushes rows to the subscribed browsers. When its
# connection fails it retries `reconnect_attempts` times (default: once, with no
# delay) and then the thread simply ends: no log line, no exception, no
# restart. The adapter keeps accepting subscriptions and the job processes keep
# writing broadcasts, so everything looks healthy while nothing reaches a
# browser until Puma restarts.
#
# That happened on 2026-11-28 when MariaDB restarted (06:44): from then on the
# signing page sat on "Approve in your signer" after Amber had signed, until a
# manual refresh.
#
# A database restart takes seconds, so retry for as long as it takes, backing
# off to 30 s and logging each attempt. The listener keeps its last message id,
# so broadcasts written during the outage are delivered once it reconnects.
require "action_cable/subscription_adapter/solid_cable"

module SolidCableListenerKeepAlive
  MAX_DELAY = 30

  private

  def retry_connecting?
    self.reconnect_attempt += 1
    delay = [ 2**(reconnect_attempt - 1), MAX_DELAY ].min
    Rails.logger.warn("SolidCable listener lost its database connection " \
                      "(attempt #{reconnect_attempt}); retrying in #{delay}s")
    sleep(delay)
    true
  end
end

ActionCable::SubscriptionAdapter::SolidCable::Listener.prepend(SolidCableListenerKeepAlive)
