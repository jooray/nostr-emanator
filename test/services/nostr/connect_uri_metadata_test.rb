# frozen_string_literal: true

require "test_helper"

# Amber shows the nostrconnect:// client metadata on its approval screen and
# in its list of connected apps: the name, the site and the icon.
class ConnectUriMetadataTest < ActiveSupport::TestCase
  def params_of(uri)
    URI.decode_www_form(uri.split("?", 2).last).group_by(&:first).transform_values { |v| v.map(&:last) }
  end

  test "a fresh login URI names the app and points at its public icon" do
    data = Nostr::AuthService.new.generate_connect_uri
    params = params_of(data[:uri])
    base = Nostr::AuthService.new.canonical_url.chomp("/")

    assert_equal [ "Emanator" ], params["name"]
    assert_equal [ base ], params["url"]
    assert_equal [ "#{base}/icon.png" ], params["image"]
    assert File.exist?(Rails.root.join("public/icon.png")), "the advertised icon must exist"
  end

  test "reloading a pairing shows the same URI, icon included" do
    data = Nostr::AuthService.new.generate_connect_uri
    session = NostrAuthSession.order(:created_at).last
    again = Accounts::Pairing.connect_data(session)

    assert_equal data[:uri], again[:uri]
  end
end
