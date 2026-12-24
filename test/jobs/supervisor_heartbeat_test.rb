# frozen_string_literal: true

require_relative "../test_helper"
require_relative "job_test_helper"

# Both supervisor jobs renew their lock from a heartbeat thread. The supervisor
# exits after a round number of seconds, exactly when a beat is due, so a killed
# heartbeat regularly died inside a cache query. In production that left the
# MySQL connection "in use by a terminated fiber" and the lock unreleased.
class SupervisorHeartbeatTest < ActiveSupport::TestCase
  include CacheHelper
  include JobTestHelper

  { Nip46SupervisorJob => Nostr::Nip46Supervisor, DmSupervisorJob => Nostr::DmSupervisor }.each do |job, supervisor_class|
    test "#{job} lets a running heartbeat finish and releases the lock" do
      beating = Queue.new
      completed = false
      cache = Rails.cache
      original_write = cache.method(:write)
      cache.define_singleton_method(:write) do |key, value, **options|
        next original_write.call(key, value, **options) if options[:unless_exist]

        beating << true
        sleep 0.3 # a slow query, and the supervisor returns in the middle of it
        original_write.call(key, value, **options).tap { completed = true }
      end

      supervisor = Object.new
      supervisor.define_singleton_method(:run) { beating.pop(timeout: 5) }
      supervisor.define_singleton_method(:stop!) { nil }

      with_lock_ttl(job, 0.3) do
        stub_class_method(supervisor_class, :new, ->(*_a, **_k) { supervisor }) { job.new.perform }
      end

      assert completed, "the heartbeat was killed in the middle of a query"
      assert_nil Rails.cache.read(job::LOCK_KEY)
    end
  end

  private

  def with_lock_ttl(job, ttl)
    original = job::LOCK_TTL
    silence_warnings { job.const_set(:LOCK_TTL, ttl) }
    yield
  ensure
    silence_warnings { job.const_set(:LOCK_TTL, original) }
  end
end
