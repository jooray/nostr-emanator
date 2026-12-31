# frozen_string_literal: true

require_relative "../test_helper"
require_relative "job_test_helper"

# Regression cover for the messaging queue piling up duplicate jobs when
# producers (recurring tasks, poll loop, DM supervisor) enqueue faster than
# workers drain.
class UniqueEnqueueTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include JobTestHelper
  include CacheHelper

  def test_import_legacy_dms_enqueues_only_once_per_account
    first = nil
    duplicate = nil
    assert_enqueued_jobs 1, only: ImportLegacyDmsJob do
      first = ImportLegacyDmsJob.perform_later(42)
      duplicate = ImportLegacyDmsJob.perform_later(42)
      ImportLegacyDmsJob.perform_later(42)
    end

    assert first.successfully_enqueued?
    assert_equal false, duplicate

    # A different account gets its own slot.
    assert_enqueued_jobs 1, only: ImportLegacyDmsJob do
      ImportLegacyDmsJob.perform_later(43)
    end
  end

  def test_import_legacy_dms_holds_lock_until_perform_finishes_then_allows_reenqueue
    ImportLegacyDmsJob.perform_later(42)
    assert_enqueued_jobs 1, only: ImportLegacyDmsJob

    # While queued, a second enqueue is dropped.
    ImportLegacyDmsJob.perform_later(42)
    assert_enqueued_jobs 1, only: ImportLegacyDmsJob

    # Running the job (even when the account is missing and discarded) releases
    # the lock in ensure so the next poll can enqueue again.
    perform_enqueued_jobs(only: ImportLegacyDmsJob)

    assert_enqueued_jobs 1, only: ImportLegacyDmsJob do
      ImportLegacyDmsJob.perform_later(42)
    end
  end

  def test_decrypt_gift_wraps_enqueues_only_once_per_account_and_releases_on_start
    assert_enqueued_jobs 1, only: DecryptGiftWrapsJob do
      4.times { DecryptGiftWrapsJob.perform_later(7) }
    end

    # Releasing on before_perform lets a new wrap arriving mid-run queue one
    # follow-up job, but not a flood.
    perform_enqueued_jobs(only: DecryptGiftWrapsJob)

    assert_enqueued_jobs 1, only: DecryptGiftWrapsJob do
      2.times { DecryptGiftWrapsJob.perform_later(7) }
    end
  end

  def test_poll_direct_messages_deduplicates_global_and_per_account_separately
    assert_enqueued_jobs 1, only: PollDirectMessagesJob do
      3.times { PollDirectMessagesJob.perform_later }
    end

    assert_enqueued_jobs 1, only: PollDirectMessagesJob do
      2.times { PollDirectMessagesJob.perform_later(99) }
    end
  end

  def test_recurring_messaging_jobs_deduplicate_without_arguments
    assert_enqueued_jobs 1, only: SweepStuckGiftWrapsJob do
      3.times { SweepStuckGiftWrapsJob.perform_later }
    end

    assert_enqueued_jobs 1, only: FlushReadStatesJob do
      5.times { FlushReadStatesJob.perform_later }
    end
  end

  def test_lock_is_released_when_enqueue_raises
    failing_adapter = Object.new
    failing_adapter.define_singleton_method(:enqueue) { |_job| raise "db down" }

    job = ImportLegacyDmsJob.new(55)
    stub_class_method(ImportLegacyDmsJob, :queue_adapter, -> { failing_adapter }) do
      assert_raises(RuntimeError) { job.enqueue }
    end

    assert_enqueued_jobs 1, only: ImportLegacyDmsJob do
      ImportLegacyDmsJob.perform_later(55)
    end
  end

  def test_lock_expires_after_ttl_if_worker_never_runs
    assert_enqueued_jobs 1, only: ImportLegacyDmsJob do
      ImportLegacyDmsJob.perform_later(88)
    end

    travel 61.minutes do
      assert_enqueued_jobs 1, only: ImportLegacyDmsJob do
        ImportLegacyDmsJob.perform_later(88)
      end
    end
  end
end
