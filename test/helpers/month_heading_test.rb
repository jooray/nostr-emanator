require "test_helper"

class MonthHeadingTest < ActionView::TestCase
  include ApplicationHelper

  test "the month stands alone in the nominative in every language" do
    { en: "December 2026", sk: "december 2026", cs: "prosinec 2026", es: "diciembre 2026" }.each do |locale, expected|
      I18n.with_locale(locale) { assert_equal expected, month_heading(Date.new(2026, 12, 1)) }
    end
  end
end
