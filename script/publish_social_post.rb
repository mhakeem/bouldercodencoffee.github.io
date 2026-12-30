#!/usr/bin/env ruby
# frozen_string_literal: true

# Posts `social_post` frontmatter to Mastodon + Slack, skipping page/platform
# pairs already in data/social_automation/posted.yml.
#
# Usage:
#   script/publish_social_post.rb                       # every unposted page
#   script/publish_social_post.rb path/to/2026-08-19-the-rayback.md

require "bundler/setup"
require_relative "lib/frontmatter"
require_relative "lib/paths"
require_relative "lib/posted_ledger"
require_relative "lib/mountain_time"
require_relative "services/social_media/social_media_service_manager"

module PublishSocialPost
  # @param argv [Array<String>] ARGV; argv[0] is an optional event file path
  # @param ledger [PostedLedger]
  # @param dir [String] event page directory scanned when no path is given
  # @param now [Time]
  # @raise [RuntimeError] if the named file has no social_post frontmatter field
  # @raise [SystemExit] status 1 if any platform fails
  # @return [void]
  def self.call(argv, ledger: PostedLedger.new, dir: Paths::EVENTS_DIR, now: Time.now)
    path = argv[0]
    path ? publish_file(path, ledger:) : publish_pending(ledger:, dir:, now:)
  end

  # @param path [String]
  # @param ledger [PostedLedger]
  # @return [void]
  def self.publish_file(path, ledger:)
    frontmatter, = Frontmatter.read(path)
    message = frontmatter["social_post"] || raise("#{path} has no social_post frontmatter field")

    exit 1 unless announce(ledger_page(path, frontmatter), message, ledger:)
  end

  # @param ledger [PostedLedger]
  # @param dir [String]
  # @param now [Time]
  # @return [void]
  def self.publish_pending(ledger:, dir:, now:)
    failed = false

    Dir[File.join(dir, "*.md")].sort.each do |path|
      frontmatter, = Frontmatter.read(path)
      message = frontmatter["social_post"]
      cancelled = frontmatter["cancelled"] == true
      next if message.nil? || past?(frontmatter["meeting_date"], now:, cancelled:)

      failed = true unless announce(ledger_page(path, frontmatter), message, ledger:)
    end

    exit 1 if failed
  end

  # Posts to the platforms this page has not reached, recording each success.
  #
  # @param page [String] page basename, no extension
  # @param message [String]
  # @param ledger [PostedLedger]
  # @return [Boolean] whether every attempted platform succeeded
  def self.announce(page, message, ledger:)
    platforms = SocialMediaServiceManager.platforms.reject { |name, _| ledger.posted?(page, name) }
    return true if platforms.empty?

    results = SocialMediaServiceManager.post_to_all(message, platforms: platforms)
    results.each do |result|
      ledger.record(page:, platform: result.platform, ref: result.ref) if result.success?
    end

    failures = results.select(&:failure?)
    failures.each { |result| warn "#{result.platform}: #{result.error}" }
    return false unless failures.empty?

    puts "Posted: #{message}"
    true
  end

  # True once the meetup day has begun in Denver time; cancellations get the
  # full day.
  #
  # @param meeting_date [Date, Time, nil]
  # @param now [Time]
  # @param cancelled [Boolean]
  # @return [Boolean]
  def self.past?(meeting_date, now:, cancelled: false)
    return false if meeting_date.nil?

    day = MountainTime.denver_date(meeting_date)
    cutoff = MountainTime.on((cancelled ? day + 1 : day).iso8601, hour: 0)
    now >= cutoff
  end

  # Cancellation announcements get their own ledger key so a week that was
  # already announced still posts the cancellation.
  #
  # @param path [String]
  # @param frontmatter [Hash]
  # @return [String]
  def self.ledger_page(path, frontmatter)
    name = page_name(path)
    frontmatter["cancelled"] ? "#{name}:cancelled" : name
  end

  # @param path [String]
  # @return [String]
  def self.page_name(path) = File.basename(path, ".md")
end

PublishSocialPost.call(ARGV) if __FILE__ == $PROGRAM_NAME
