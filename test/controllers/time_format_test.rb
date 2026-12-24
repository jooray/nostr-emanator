# frozen_string_literal: true

require_relative "../test_helper"

# Settings → Time format: one choice that the pickers and every printed time
# follow. Nothing changes for a user who never opened it.
class TimeFormatTest < ActionDispatch::IntegrationTest
  include NostrTestHelper
  include SessionHelper

  def setup
    @user = create_signed_in_user
    @user.update!(timezone: "Europe/Bratislava", locale: "en")
    @account = @user.accounts.create!(
      pubkey_hex: SecureRandom.hex(32), display_name: "Paired", signer_pubkey: SecureRandom.hex(32),
      app_privkey: SecureRandom.hex(32), app_pubkey: SecureRandom.hex(32)
    )
    @at = Time.find_zone!("Europe/Bratislava").local(2027, 9, 14, 14, 5)
    @post = @account.posts.create!(content: "Release check", status: "scheduled", scheduled_at: @at)
  end

  def test_settings_offer_the_three_choices_and_save_one
    get edit_user_path
    assert_select "#time-format input[type=radio][name='user[time_format]']", count: 3
    assert_select "#time-format input[checked]", count: 1
    assert_select "#time-format input[value=''][checked]"

    patch user_path, params: { user: { time_format: "24" } }
    assert_redirected_to edit_user_path(anchor: "time-format")
    assert_equal "24", @user.reload.time_format
    assert_equal "en", @user.locale, "the other settings stay"

    follow_redirect!
    assert_select "#time-format input[value='24'][checked]"

    patch user_path, params: { user: { time_format: "" } }
    assert_nil @user.reload.time_format
  end

  def test_an_unknown_format_is_not_stored
    patch user_path, params: { user: { time_format: "25" } }
    assert_nil @user.reload.time_format
  end

  def test_the_choice_reaches_the_browser
    draft = @account.posts.create!(content: "Not yet", status: "draft")
    get schedule_post_path(draft)
    assert_select "body[data-local-time-hours-value='']"
    assert_select "[data-controller='post-scheduler'][data-post-scheduler-hours-value='']"

    @user.update!(time_format: "24")
    get schedule_post_path(draft)
    assert_select "body[data-local-time-hours-value='24']"
    assert_select "[data-controller='post-scheduler'][data-post-scheduler-hours-value='24']"
  end

  def test_an_existing_user_sees_what_they_saw_before
    assert_equal [ "14:05", "14:05", "Sep 14, 2027 14:05" ], printed_times
  end

  def test_24_hours_everywhere
    @user.update!(time_format: "24")
    assert_equal [ "14:05", "14:05", "Sep 14, 2027 14:05" ], printed_times
  end

  def test_12_hours_everywhere
    @user.update!(time_format: "12")
    assert_equal [ "2:05 PM", "2:05 PM", "Sep 14, 2027 2:05 PM" ], printed_times

    @post.update!(scheduled_at: @at.change(hour: 0, min: 5))
    assert_equal [ "12:05 AM", "12:05 AM", "Sep 14, 2027 12:05 AM" ], printed_times
  end

  def test_12_hours_in_every_language
    @user.update!(time_format: "12")
    %w[sk cs es].each do |locale|
      @user.update!(locale: locale)
      printed_times.each { |time| assert_match(/\b2:05 PM\z/, time, locale) }
    end
  end

  private

  # The calendar cell, the row in the post list, the post's own page.
  def printed_times
    get calendar_path(month: "2027-09-01")
    calendar = css_select("a[href='#{post_path(@post)}'] .tabular").first
    get account_posts_path(@account)
    row = css_select("a.hour").first
    get post_path(@post)
    page = css_select("time[data-local-time-format='datetime']").first
    [ calendar, row, page ].map { |node| node.text.squish }
  end
end
