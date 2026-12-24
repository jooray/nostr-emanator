# frozen_string_literal: true

require_relative "../../jobs/job_test_helper"

class BlossomServerListTest < ActiveSupport::TestCase
  include JobTestHelper
  include CacheHelper

  def servers(account, events)
    queries = 0
    run = lambda do |*, **|
      queries += 1
      events
    end
    stub_class_method(Nostr::RelayQuery, :run, run) do
      stub_class_method(Security::UrlGuard, :safe_relay?, ->(*) { true }) do
        [ Nostr::BlossomServerList.new(account).servers, queries ]
      end
    end
  end

  def list(created_at, *urls) = { "created_at" => created_at, "tags" => urls.map { |u| [ "server", u ] } }

  test "the account's newest published list is used, in its order" do
    events = [ list(1, "https://old.example"), list(2, "https://a.example/", "https://B.example", "https://a.example") ]
    assert_equal [ "https://a.example", "https://b.example" ], servers(build_account, events).first
  end

  test "a server set in Emanator is the only one used" do
    account = build_account
    account.blossom_server = "https://mine.example/"
    assert_equal [ [ "https://mine.example" ], 0 ], servers(account, [ list(1, "https://a.example") ])
  end

  test "the default is used only when there is nothing else" do
    assert_equal Nostr::BlossomServerList.defaults, servers(build_account, []).first
    assert_equal Nostr::BlossomServerList.defaults, servers(build_account, nil).first
  end

  test "junk in a published list is dropped and the length is capped" do
    junk = list(1, "ftp://x.example", "not a url", "https://u:p@x.example", nil, *(1..9).map { |n| "https://s#{n}.example" })
    assert_equal (1..4).map { |n| "https://s#{n}.example" }, servers(build_account, [ junk ]).first
  end

  test "the list is remembered" do
    account = build_account
    _, first = servers(account, [ list(1, "https://a.example") ])
    found, second = servers(account, [])
    assert_operator first, :>, 0
    assert_equal 0, second
    assert_equal [ "https://a.example" ], found
  end
end
