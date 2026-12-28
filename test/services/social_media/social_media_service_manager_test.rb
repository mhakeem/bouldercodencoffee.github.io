# frozen_string_literal: true

require_relative "../../test_helper"
require_relative "../../../script/services/social_media/social_media_service_manager"

class SocialMediaServiceManagerTest < Minitest::Test
  RecordingService = Struct.new(:posts) do
    def post(message)
      posts << message
    end
  end

  def test_one_platform_failing_does_not_block_the_other
    posts = []
    platforms = {
      broken: -> { raise "boom" },
      working: -> { RecordingService.new(posts) }
    }

    log = capture_log { SocialMediaServiceManager.post_to_all("hello", platforms: platforms) }

    assert_equal ["hello"], posts
    assert_includes log, "broken posting failed"
  end

  def test_platforms_include_one_target_per_slack_channel
    with_env("SLACK_CHANNELS" => "general, random") do
      names = SocialMediaServiceManager.platforms.keys.map(&:to_s).sort

      assert_equal %w[mastodon slack:general slack:random], names
    end
  end

  def test_default_platforms_post_to_the_real_services
    with_env("SLACK_API_TOKEN" => "test-token", "SLACK_CHANNELS" => "general, random",
      "MASTODON_BASE_URL" => "https://mastodon.example", "MASTODON_API_TOKEN" => "test-token") do
      stub_request(:post, "https://slack.com/api/chat.postMessage").to_return(status: 200, body: {ok: true, ts: "123.456"}.to_json)
      stub_request(:post, "https://mastodon.example/api/v1/statuses").to_return(status: 200, body: {id: "1", url: "https://mastodon.example/1"}.to_json)

      results = nil
      capture_log { results = SocialMediaServiceManager.post_to_all("hello") }

      assert_equal %w[mastodon slack:general slack:random], results.map { |r| r.platform.to_s }.sort
      assert results.all?(&:success?)
    end
  end

  def test_one_slack_channel_failing_does_not_discard_the_others
    with_env("SLACK_API_TOKEN" => "test-token", "SLACK_CHANNELS" => "broken, general",
      "MASTODON_BASE_URL" => "https://mastodon.example", "MASTODON_API_TOKEN" => "test-token") do
      stub_request(:post, "https://slack.com/api/chat.postMessage")
        .with(body: hash_including("channel" => "broken"))
        .to_return(status: 200, body: {ok: false, error: "channel_not_found"}.to_json)
      stub_request(:post, "https://slack.com/api/chat.postMessage")
        .with(body: hash_including("channel" => "general"))
        .to_return(status: 200, body: {ok: true, ts: "123.456"}.to_json)
      stub_request(:post, "https://mastodon.example/api/v1/statuses").to_return(status: 200, body: {id: "1", url: "https://mastodon.example/1"}.to_json)

      results = nil
      capture_log { results = SocialMediaServiceManager.post_to_all("hello") }

      by_platform = results.to_h { |result| [result.platform, result] }
      assert by_platform[:"slack:broken"].failure?
      assert_equal "123.456", by_platform[:"slack:general"].ref
      assert_equal "https://mastodon.example/1", by_platform[:mastodon].ref
    end
  end
end
