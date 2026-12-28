# frozen_string_literal: true

require "slack-ruby-client"
require_relative "social_media_service_base"
require_relative "../../value_objects/post_result"

class SlackService < SocialMediaServiceBase
  # @return [Array<String>] configured channel names or ids
  def self.channels
    ENV.fetch("SLACK_CHANNELS", "").split(",").map(&:strip).reject(&:empty?)
  end

  # @param channel [String]
  def initialize(channel)
    super()
    @channel = channel
    Slack.configure { |config| config.token = ENV.fetch("SLACK_API_TOKEN") }
    @client = Slack::Web::Client.new
  end

  def post(message)
    ts = @client.chat_postMessage(channel: @channel, text: message).ts
    logger.info "Posted to Slack channel: #{@channel}"
    PostResult.success(platform, ref: ts)
  rescue => e
    logger.error "Failed to post to #{@channel}: #{e.message}"
    PostResult.failure(platform, e.message)
  end

  private

  def platform = :"slack:#{@channel}"
end
