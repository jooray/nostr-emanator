# frozen_string_literal: true

require "test_helper"

# See config/initializers/solid_cable_listener.rb: without the patch the
# listener thread ends silently after one failed reconnect, and live updates
# (signing progress, publishing) stop until Puma restarts.
class SolidCableListenerTest < ActiveSupport::TestCase
  Listener = ActionCable::SubscriptionAdapter::SolidCable::Listener

  test "the listener never gives up reconnecting" do
    listener = Listener.allocate
    listener.instance_variable_set(:@reconnect_attempt, 0)
    delays = []
    listener.define_singleton_method(:sleep) { |s| delays << s }

    results = Array.new(10) { listener.send(:retry_connecting?) }

    assert results.all?
    assert_equal [ 1, 2, 4, 8, 16, 30, 30, 30, 30, 30 ], delays
  end

  test "the listener thread survives a database outage and delivers afterwards" do
    failures = 3
    delivered = Queue.new

    listener = Listener.allocate
    listener.instance_variable_set(:@reconnect_attempt, 0)
    listener.define_singleton_method(:sleep) { |_| }
    listener.define_singleton_method(:listen) do
      if (failures -= 1) >= 0
        raise ActiveRecord::ConnectionNotEstablished, "MariaDB is restarting"
      end
      delivered << :ok
    end

    thread = Thread.new do
      listener.listen
    rescue *Listener::CONNECTION_ERRORS
      retry if listener.send(:retry_connecting?)
    end
    thread.join(5)

    assert_equal :ok, delivered.pop(timeout: 1)
    assert_equal 3, listener.instance_variable_get(:@reconnect_attempt)
  end
end
