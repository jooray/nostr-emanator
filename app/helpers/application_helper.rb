module ApplicationHelper
  # Language names are always shown in their own language, so a visitor who
  # landed in the wrong one can still find theirs.
  LOCALE_NAMES = { "en" => "English", "sk" => "Slovenčina", "cs" => "Čeština", "es" => "Español" }.freeze

  # The `js` subtree for the current locale, over English so a key missing
  # from a translation still reads as something instead of its key.
  def js_translations
    english = I18n.t("js", locale: :en, default: {})
    return english if I18n.locale == :en

    english.deep_merge(I18n.t("js", default: {}))
  end

  # `awaiting_signature` reads as internal jargon to end users — show a
  # friendlier label everywhere a post/repost status is displayed (L28).
  # Looked up at call time (config/locales/core: status_labels.*) so it follows
  # the request's language; an unknown status still reads as itself.
  def status_label(status)
    return status.to_s.humanize if status.blank?

    I18n.t("status_labels.#{status}", default: status.to_s.humanize)
  end

  def local_time(time, format: "datetime")
    return "" if time.nil?

    # Rendered server-side in the user's own zone (ApplicationController sets
    # Time.zone per request), so this text is already correct and the client-side
    # pass in local_time_controller.js agrees with it instead of replacing a UTC
    # value a moment later. It still runs, because a user reading from a second
    # machine in another zone should see that machine's clock.
    #
    # The fallback used to be suffixed "UTC" unconditionally. That was true when
    # the server rendered UTC and is a lie now, so the zone is named from the
    # instant itself — and the title keeps the unambiguous absolute one (L24).
    local = time.in_time_zone(Time.zone)
    fallback = case format
    when "time" then clock_l(local, :app_time)
    when "date" then I18n.l(local, format: :app_date)
    when "short" then clock_l(local, :app_short)
    else clock_l(local, :app_datetime)
    end
    tag.time(
      fallback,
      datetime: local.iso8601,
      title: "#{local.strftime('%Y-%m-%d %H:%M:%S %Z')} · #{time.utc.strftime('%H:%M UTC')}",
      data: { local_time_format: format }
    )
  end

  # l(time, format: …) on the clock the user chose. The locale formats are
  # written for 24 hours; "AM"/"PM" is not translated because the date picker
  # shows it that way too. A broadcast from a job has no current_user: it
  # renders the default and local_time_controller.js puts the page's clock on it.
  def clock_l(time, format)
    pattern = I18n.t("time.formats.#{format}")
    pattern = pattern.sub("%H:%M", "%-I:%M #{time.hour < 12 ? "AM" : "PM"}") if current_user&.time_format == "12"
    I18n.l(time, format: pattern)
  end

  # The hour on its own, for a list or a calendar cell, where AM/PM is set
  # smaller than the digits so the column keeps its width.
  def clock_hour(time)
    digits, meridiem = clock_l(time, :app_time).split
    return digits unless meridiem

    safe_join([ digits, tag.span(" #{meridiem}", class: "meridiem") ])
  end

  # "December 2026" for a page heading. Slovak and Czech need the nominative
  # here, while %B gives the genitive used inside a full date.
  def month_heading(date)
    "#{t("calendar.index.month_names")[date.month - 1]} #{date.year}"
  end

  def nevent_url(nevent, viewer = nil)
    viewer ||= current_user&.event_viewer || "njump"
    case viewer
    when "yakihonne"
      "https://yakihonne.com/note/#{nevent}"
    else
      "https://njump.me/#{nevent}"
    end
  end

  # X (Twitter)'s compose window with the text already in it. `intent/post` is
  # the current path; the old `intent/tweet` still redirects, but no need to
  # rely on that. The Android app builds the same URL from the same text.
  def x_share_url(text)
    "https://x.com/intent/post?text=#{URI.encode_www_form_component(text)}"
  end

  # The networks without a prefilled-text URL, in the order the post page shows
  # them: [network, url to open, label] for the ones this user turned on.
  def copy_share_targets(user)
    [
      [ "facebook", "https://www.facebook.com/post/create", t("posts.show.share_on_facebook") ],
      [ "linkedin", "https://www.linkedin.com/feed/?shareActive=true", t("posts.show.share_on_linkedin") ]
    ].select { |network, _, _| user.public_send("#{network}_share?") }
  end

  def interaction_type_badge_class(type)
    case type.to_sym
    when :reply
      "bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-200"
    when :quote
      "bg-purple-100 text-purple-800 dark:bg-purple-900 dark:text-purple-200"
    when :mention
      "bg-gray-100 text-gray-800 dark:bg-gray-700 dark:text-gray-200"
    else
      "bg-gray-100 text-gray-800 dark:bg-gray-700 dark:text-gray-200"
    end
  end

  def nprofile_url(npub, viewer = nil)
    viewer ||= current_user&.event_viewer || "njump"
    case viewer
    when "yakihonne"
      "https://yakihonne.com/profile/#{npub}"
    else
      "https://njump.me/#{npub}"
    end
  end
end
