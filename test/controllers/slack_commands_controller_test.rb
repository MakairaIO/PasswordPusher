# frozen_string_literal: true

require "test_helper"

class SlackCommandsControllerTest < ActionDispatch::IntegrationTest
  SECRET = "test-signing-secret"

  setup do
    @old_secret = ENV["PWP_SLACK_SIGNING_SECRET"]
    ENV["PWP_SLACK_SIGNING_SECRET"] = SECRET
  end

  teardown do
    ENV["PWP_SLACK_SIGNING_SECRET"] = @old_secret
    Settings.reload!
  end

  def slack_post(params, secret: SECRET, timestamp: Time.now.to_i)
    body = URI.encode_www_form(params)
    signature = "v0=" + OpenSSL::HMAC.hexdigest("SHA256", secret, "v0:#{timestamp}:#{body}")
    post slack_command_path, params: body, headers: {
      "Content-Type" => "application/x-www-form-urlencoded",
      "X-Slack-Request-Timestamp" => timestamp.to_s,
      "X-Slack-Signature" => signature
    }
  end

  test "creates a text push from a multi-word secret" do
    assert_difference("Push.count", 1) do
      slack_post({command: "/pwpush", text: "user: admin pass: s3cr3t!"})
    end
    assert_response :success

    push = Push.last
    assert push.text?
    assert_equal "user: admin pass: s3cr3t!", push.payload
    assert_includes response.body, "/p/#{push.url_token}"
  end

  test "honours the retrieval step default" do
    Settings.pw.enable_retrieval_step = true
    Settings.pw.retrieval_step_default = true
    slack_post({command: "/pwpush", text: "correct horse battery staple"})
    assert Push.last.retrieval_step
    assert_includes response.body, "/p/#{Push.last.url_token}/r"
  end

  test "help and weak passwords do not create pushes" do
    assert_no_difference("Push.count") do
      slack_post({command: "/pwpush", text: "help"})
      assert_includes response.body, "Usage"
      slack_post({command: "/pwpush", text: "password"})
      assert_includes response.body, "Come on"
      slack_post({command: "/other", text: "x"})
      assert_includes response.body, "Unknown command"
    end
  end

  test "rejects requests with a bad signature" do
    assert_no_difference("Push.count") do
      slack_post({command: "/pwpush", text: "hunter22!"}, secret: "wrong")
    end
    assert_response :unauthorized
  end

  test "rejects replayed (old) requests" do
    assert_no_difference("Push.count") do
      slack_post({command: "/pwpush", text: "hunter22!"}, timestamp: 10.minutes.ago.to_i)
    end
    assert_response :unauthorized
  end

  test "accepts unsigned requests when no signing secret is configured" do
    ENV.delete("PWP_SLACK_SIGNING_SECRET")
    assert_difference("Push.count", 1) do
      post slack_command_path, params: {command: "/pwpush", text: "hunter22 and more"}
    end
    assert_response :success
  end
end
