# frozen_string_literal: true

# Makaira fork: Slack slash command `/pwpush <secret>`.
#
# Upstream removed the Slack integration in Nov 2023 (#1626); this is a port of
# the old CommandsController onto the current Push model.
#
# Optional Slack request signature check
# (https://api.slack.com/authentication/verifying-requests-from-slack):
# when PWP_SLACK_SIGNING_SECRET is set, unsigned/forged requests are rejected.
# When it is not set, any request is accepted, like the old controller. That is
# acceptable because anonymous push creation is open via the web form/API anyway.
class SlackCommandsController < ApplicationController
  include LogEvents

  skip_before_action :verify_authenticity_token
  before_action :verify_slack_signature

  MAX_REQUEST_AGE = 5.minutes

  # Rough (& incomplete) list of passwords that should never be used.
  BAD_PASSWORDS = %w[1234 12345 123456 1234567 password
    qwerty football baseball welcome abc123
    dragon secret solo princess letmein asdf].freeze

  def create
    unless params[:command] == "/pwpush" && params[:text].is_a?(String)
      return reply("Unknown command.")
    end

    # The whole text is the secret, so secrets containing spaces work.
    secret = params[:text].strip

    if secret.empty? || %w[help -h usage].include?(secret.downcase)
      return reply("Usage: /pwpush <password>")
    elsif BAD_PASSWORDS.include?(secret.downcase)
      return reply("Come on.  Do you really want to use that password?  Put in a bit of effort and try again.")
    end

    push = Push.new(kind: "text", payload: secret)
    settings = push.settings_for_kind
    push.retrieval_step = settings.enable_retrieval_step == true && settings.retrieval_step_default == true
    push.deletable_by_viewer = settings.enable_deletable_pushes == true && settings.deletable_pushes_default == true

    if push.save
      log_creation(push)
      reply("Pushed password with #{push.expire_after_days} days and #{push.expire_after_views} views expiration: " \
            "#{helpers.secret_url(push)}")
    else
      reply("Could not create push: #{push.errors.full_messages.to_sentence}")
    end
  end

  private

  # Slack shows a 200 text/plain response to the invoking user only.
  def reply(text)
    render plain: text, layout: false
  end

  def verify_slack_signature
    signing_secret = ENV["PWP_SLACK_SIGNING_SECRET"].to_s
    return if signing_secret.empty?

    timestamp = request.headers["X-Slack-Request-Timestamp"].to_s
    signature = request.headers["X-Slack-Signature"].to_s

    valid = timestamp.match?(/\A\d+\z/) &&
      (Time.now.to_i - timestamp.to_i).abs <= MAX_REQUEST_AGE &&
      signature.present? &&
      ActiveSupport::SecurityUtils.secure_compare(
        signature,
        "v0=" + OpenSSL::HMAC.hexdigest("SHA256", signing_secret, "v0:#{timestamp}:#{request.raw_post}")
      )

    head :unauthorized unless valid
  end
end
