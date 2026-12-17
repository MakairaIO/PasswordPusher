# frozen_string_literal: true

require "test_helper"

class MakairaBrandingTest < ActionDispatch::IntegrationTest
  setup do
    Settings.brand.makaira_host_branding = true
  end

  teardown do
    Settings.reload!
  end

  test "secrets.makaira.io shows Makaira branding" do
    host! "secrets.makaira.io"
    get new_push_path(tab: "text")
    assert_response :success
    assert_includes response.body, "Makaira Secrets"
    assert_includes response.body, "logo-Makaira"
    assert_not_includes response.body, "logo-Marmalade"
  end

  test "other hosts show Marmalade branding" do
    host! "secrets.example.com"
    get new_push_path(tab: "text")
    assert_response :success
    assert_includes response.body, "Marmalade Secrets"
    assert_includes response.body, "logo-Marmalade"
    assert_not_includes response.body, "logo-transparent-sm-bare"
  end

  test "disabled host branding falls back to Settings.brand" do
    Settings.brand.makaira_host_branding = false
    host! "secrets.makaira.io"
    get new_push_path(tab: "text")
    assert_includes response.body, Settings.brand.title
    assert_not_includes response.body, "logo-Makaira"
  end

  test "Push It button comes before the expiration settings and options are hidden" do
    get new_push_path(tab: "text")
    body = response.body
    assert body.index("Push It!") < body.index("Expire secret link and delete after")
    assert_match(/id='cookie-save' class='[^']*d-none/, body)
  end
end
