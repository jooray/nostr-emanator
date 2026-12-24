# frozen_string_literal: true

require_relative "../test_helper"

class PwaManifestTest < ActionDispatch::IntegrationTest
  test "the manifest is served to a client that asks for HTML" do
    get "/manifest", headers: { "Accept" => "text/html,application/xhtml+xml" }

    assert_response :success
    assert_equal "Emanator", response.parsed_body["name"]
  end
end
