# frozen_string_literal: true

# Prevents piling up identical jobs in the queue when a producer (recurring
# schedule, poll loop, supervisor) enqueues faster than workers can drain.
#
# Claimed on enqueue via Rails.cache (`unless_exist: true`) and released when
# the job starts (`release: :before_perform`, the default) or finishes
# (`release: :after_perform`). A TTL bounds the lock if a worker dies before
# the job ever runs.
module UniqueEnqueue
  extend ActiveSupport::Concern

  class_methods do
    def unique_enqueue(key: nil, ttl: 1.hour, release: :before_perform)
      around_enqueue do |job, block|
        lock_key = job.unique_enqueue_key(key)
        next unless Rails.cache.write(lock_key, true, unless_exist: true, expires_in: ttl)

        begin
          block.call
        rescue StandardError
          Rails.cache.delete(lock_key)
          raise
        end
      end

      if release == :after_perform
        around_perform do |job, block|
          block.call
        ensure
          Rails.cache.delete(job.unique_enqueue_key(key))
        end
      else
        before_perform do |job|
          Rails.cache.delete(job.unique_enqueue_key(key))
        end
      end
    end
  end

  def unique_enqueue_key(key_proc)
    scope = key_proc ? instance_exec(&key_proc) : arguments
    "job_unique_enqueue:#{self.class.name}:#{Array(scope).map(&:to_s).join(":")}"
  end
end
