# frozen_string_literal: true

# Makaira fork: per-hostname branding.
#
# Upstream only supports one brand per instance (Settings.brand). We serve
# Makaira and Marmalade from the same instance, so the brand is picked from the
# request host. Anything not set here (tagline, icons, footer, mails) falls back
# to Settings.brand.
#
# Toggle: Settings.brand.makaira_host_branding (on by default, off in the test
# env so upstream's branding tests keep running against Settings.brand).
#
# Views use #brand_title instead of Settings.brand.title; ApplicationHelper#brand_logo_srcs
# reads the logo from #current_brand.
module MakairaBrandingHelper
  Brand = Data.define(:title, :logo)

  MAKAIRA = Brand.new(title: "Makaira Secrets", logo: "makaira/logo-Makaira.svg")
  MARMALADE = Brand.new(title: "Marmalade Secrets", logo: "makaira/logo-Marmalade.svg")

  HOST_BRANDS = {
    "secrets.makaira.io" => MAKAIRA
  }.freeze
  DEFAULT_BRAND = MARMALADE

  # Returns nil when disabled (brand.makaira_host_branding: false), so
  # Settings.brand applies as in upstream.
  def current_brand
    return nil unless Settings.brand&.makaira_host_branding

    host = (respond_to?(:request) && request) ? request.host.to_s.downcase : nil
    HOST_BRANDS.fetch(host, DEFAULT_BRAND)
  end

  def brand_title
    current_brand&.title || Settings.brand.title
  end
end
