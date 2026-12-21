# frozen_string_literal: true

require_relative "../test_helper"
require_relative "job_test_helper"

class FetchAccountProfileJobTest < ActiveJob::TestCase
  include JobTestHelper
  include ActionCable::TestHelper

  PROFILE = {
    display_name: "Routstr-Confidential",
    username: "Routstr-Confidential",
    about: "Confidential routing for everyone",
    picture: "https://example.com/routstr.png",
    nip05: nil
  }.freeze

  # Minitest 6 dropped mocks; keep the tests off the network by swapping the
  # constructor, and always put it back.
  def with_profile(profile)
    fetcher = Object.new
    fetcher.define_singleton_method(:fetch) { |_pubkey| profile }

    stub_class_method(Nostr::ProfileFetcher, :new, ->(*, **) { fetcher }) { yield }
  end

  def test_saves_the_profile_and_broadcasts_the_account_header
    account = build_account(signer: false)
    # For a single model streamable, Turbo's internal stream name is its GID.
    stream = account.to_gid_param

    assert_broadcasts(stream, 1) do
      with_profile(PROFILE) { FetchAccountProfileJob.perform_now(account.id) }
    end

    account.reload
    assert_equal "Routstr-Confidential", account.display_name
    assert_equal "https://example.com/routstr.png", account.picture_url

    payload = JSON.parse(broadcasts(stream).last.to_s)
    assert_includes payload, %(target="profile_header_account_#{account.id}")
    assert_includes payload, "Routstr-Confidential"
    # It replaced the wait, so the subscriber is done polling.
    refute_includes payload, "profile-settle"
  end

  # Nothing changed, so nobody's page has anything to update.
  def test_no_profile_means_no_broadcast
    account = build_account(signer: false)

    assert_no_broadcasts(account.to_gid_param) do
      with_profile(nil) { FetchAccountProfileJob.perform_now(account.id) }
    end
  end

  # A kind 0 that carries nothing at all is still a rendered header, and the
  # render happens outside a request — the helpers the partial asks for have to
  # be there, or the broadcast silently dies in the rescue below.
  def test_an_empty_profile_still_renders_the_header
    account = build_account(signer: false)
    empty = { display_name: nil, username: nil, about: nil, picture: nil, nip05: nil }

    assert_broadcasts(account.to_gid_param, 1) do
      with_profile(empty) { FetchAccountProfileJob.perform_now(account.id) }
    end
  end

  # The columns are already saved when the broadcast runs: a cable hiccup is
  # only the view, and must never look like a failed fetch.
  def test_a_broadcast_failure_never_fails_the_fetch
    account = build_account(signer: false)

    stub_class_method(Turbo::StreamsChannel, :broadcast_replace_to, ->(*, **) { raise IOError, "socket gone" }) do
      with_profile(PROFILE) { FetchAccountProfileJob.perform_now(account.id) }
    end

    assert_equal "Routstr-Confidential", account.reload.display_name
  end
end
