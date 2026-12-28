# frozen_string_literal: true

require_relative "../../test_helper"
require_relative "../../../script/services/social_media/slack_service"

class SlackServiceTest < Minitest::Test
  POST_MESSAGE_URL = "https://slack.com/api/chat.postMessage"

  def test_channels_splits_on_commas
    with_env("SLACK_CHANNELS" => "general, random") do
      assert_equal %w[general random], SlackService.channels
    end
  end

  def test_channels_is_empty_when_unset
    with_env("SLACK_CHANNELS" => nil) do
      assert_empty SlackService.channels
    end
  end

  def test_post_success_is_logged_and_returns_its_ref
    with_env("SLACK_API_TOKEN" => "test-token") do
      stub_request(:post, POST_MESSAGE_URL).to_return(status: 200, body: {ok: true, ts: "123.456"}.to_json)

      result = nil
      out = capture_log { result = SlackService.new("general").post("Hello world") }

      assert_includes out, "Posted to Slack channel: general"
      assert result.success?
      assert_equal :"slack:general", result.platform
      assert_equal "123.456", result.ref
    end
  end

  def test_post_failure_returns_a_failure_result
    with_env("SLACK_API_TOKEN" => "test-token") do
      stub_request(:post, POST_MESSAGE_URL).to_return(status: 200, body: {ok: false, error: "channel_not_found"}.to_json)

      result = nil
      out = capture_log { result = SlackService.new("broken").post("Hello world") }

      assert_includes out, "Failed to post to broken"
      assert result.failure?
      assert_equal :"slack:broken", result.platform
      assert_includes result.error, "channel_not_found"
    end
  end

  def test_initialize_raises_when_token_missing
    with_env("SLACK_API_TOKEN" => nil) do
      assert_raises(KeyError) { SlackService.new("general") }
    end
  end
end
