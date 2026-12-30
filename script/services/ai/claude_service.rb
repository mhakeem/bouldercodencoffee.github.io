# frozen_string_literal: true

require_relative "ai_service_base"

# Thin wrapper around the Claude Messages API using plain Net::HTTP (no SDK dependency).
class ClaudeService < AiServiceBase
  API_URL = "https://api.anthropic.com/v1/messages"
  ANTHROPIC_VERSION = "2026-10-21"
  DEFAULT_MODEL = "claude-haiku-5-5"

  # @param model [String]
  # @raise [ApiKeyMissingError] if ANTHROPIC_API_KEY is not set
  def initialize(model: DEFAULT_MODEL)
    super("ANTHROPIC_API_KEY")
    @model = model
  end

  # @param prompt [String]
  # @param max_tokens [Integer]
  # @return [String] generated content
  # @raise [RequestError] on unexpected response shape
  def generate_content(prompt, max_tokens: 4096)
    headers = {"content-type" => "application/json", "x-api-key" => api_key, "anthropic-version" => ANTHROPIC_VERSION}
    payload = {model: @model, max_tokens:, messages: [{role: "user", content: prompt}]}

    body = post_json(API_URL, headers:, payload:)
    text_block = body["content"]&.find { |block| block["type"] == "text" }
    text_block&.fetch("text", nil) || raise(RequestError, "Unexpected Claude API response: #{body}")
  end
end
