# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"
require "fileutils"
require_relative "../script/publish_social_post"

class PublishSocialPostTest < Minitest::Test
  FIXTURE_WITH_POST = File.join(__dir__, "fixtures", "event_with_social_post.md")
  FIXTURE_WITHOUT_POST = File.join(__dir__, "fixtures", "event_without_social_post.md")
  MESSAGE = "Code && Coffee is tomorrow (Wednesday) at The Rayback - 8am start!"
  TOMORROW = Time.now + (24 * 60 * 60)
  PAGE = "event_with_social_post"

  def setup
    @tmp = Dir.mktmpdir
    @events = File.join(@tmp, "events")
    FileUtils.mkdir_p(@events)
    @slack_channels = ENV["SLACK_CHANNELS"]
    ENV["SLACK_CHANNELS"] = "general"
  end

  def teardown
    ENV["SLACK_CHANNELS"] = @slack_channels
    FileUtils.remove_entry(@tmp)
  end

  def ledger
    @ledger ||= PostedLedger.new(File.join(@tmp, "posted.yml"))
  end

  def write_page(name, meeting_date: TOMORROW, message: MESSAGE, cancelled: false)
    frontmatter = [
      "---",
      "title: The Rayback",
      "meeting_date: #{meeting_date}",
      "social_post: #{message}",
      ("cancelled: true" if cancelled),
      "---",
      "",
      "Body.",
      ""
    ].compact.join("\n")
    File.write(File.join(@events, "#{name}.md"), frontmatter)
  end

  def scan(now: Time.now)
    PublishSocialPost.call([], ledger: ledger, dir: @events, now: now)
  end

  # Stubs post_to_all, exposing the platforms it was asked for.
  def with_platforms(results, channels: "general")
    asked = nil
    stub = lambda do |message, platforms:|
      asked = {message: message, platforms: platforms.keys}
      results
    end

    with_env("SLACK_CHANNELS" => channels) do
      SocialMediaServiceManager.stub(:post_to_all, stub) { yield -> { asked } }
    end
  end

  def test_raises_when_file_has_no_social_post_field
    error = assert_raises(RuntimeError) do
      PublishSocialPost.call([FIXTURE_WITHOUT_POST], ledger: ledger)
    end
    assert_includes error.message, "has no social_post frontmatter field"
  end

  def test_posts_the_message_and_prints_confirmation
    results = [PostResult.success(:"slack:general"), PostResult.success(:mastodon, ref: "https://example/1")]

    with_platforms(results) do |asked|
      out, = capture_io { PublishSocialPost.call([FIXTURE_WITH_POST], ledger: ledger) }

      assert_includes out, "Posted: #{MESSAGE}"
      assert_equal %w[mastodon slack:general], asked.call[:platforms].map(&:to_s).sort
    end
  end

  def test_records_each_target_that_succeeded
    results = [PostResult.success(:"slack:general", ref: "123.456"), PostResult.success(:mastodon, ref: "https://example/1")]

    with_platforms(results) do
      capture_io { PublishSocialPost.call([FIXTURE_WITH_POST], ledger: ledger) }
    end

    reloaded = PostedLedger.new(File.join(@tmp, "posted.yml"))
    assert reloaded.posted?(PAGE, :"slack:general")
    assert reloaded.posted?(PAGE, :mastodon)
    assert_equal "123.456", reloaded.entries[PAGE]["slack:general"]
    assert_equal "https://example/1", reloaded.entries[PAGE]["mastodon"]
  end

  def test_skips_a_target_already_recorded
    ledger.record(page: PAGE, platform: :mastodon, ref: "https://example/1")

    with_platforms([PostResult.success(:"slack:general")]) do |asked|
      capture_io { PublishSocialPost.call([FIXTURE_WITH_POST], ledger: ledger) }

      assert_equal [:"slack:general"], asked.call[:platforms]
    end
  end

  def test_does_nothing_when_every_target_is_recorded
    ledger.record(page: PAGE, platform: :mastodon, ref: "https://example/1")
    ledger.record(page: PAGE, platform: :"slack:general", ref: "123.456")

    called = false
    stub = ->(_message, platforms:) { called = true }

    SocialMediaServiceManager.stub(:post_to_all, stub) do
      out, = capture_io { PublishSocialPost.call([FIXTURE_WITH_POST], ledger: ledger) }

      assert_empty out
    end
    refute called
  end

  def test_exits_nonzero_and_warns_when_a_target_fails
    ledger.record(page: PAGE, platform: :mastodon, ref: "https://example/1")
    results = [PostResult.failure(:"slack:general", "channel_not_found")]

    with_platforms(results) do
      _, err = capture_io do
        assert_raises(SystemExit) { PublishSocialPost.call([FIXTURE_WITH_POST], ledger: ledger) }
      end

      assert_includes err, "slack:general: channel_not_found"
    end
  end

  def test_records_the_target_that_worked_when_another_fails
    results = [PostResult.success(:mastodon, ref: "https://example/1"), PostResult.failure(:"slack:general", "token")]

    with_platforms(results) do
      capture_io { assert_raises(SystemExit) { PublishSocialPost.call([FIXTURE_WITH_POST], ledger: ledger) } }
    end

    reloaded = PostedLedger.new(File.join(@tmp, "posted.yml"))
    assert reloaded.posted?(PAGE, :mastodon)
    refute reloaded.posted?(PAGE, :"slack:general")
  end

  def test_retries_only_the_slack_channel_that_failed
    ledger.record(page: PAGE, platform: :"slack:general", ref: "111.222")
    results = [PostResult.success(:"slack:random", ref: "333.444"), PostResult.success(:mastodon, ref: "https://example/1")]

    with_platforms(results, channels: "general, random") do |asked|
      capture_io { PublishSocialPost.call([FIXTURE_WITH_POST], ledger: ledger) }

      assert_equal %w[mastodon slack:random], asked.call[:platforms].map(&:to_s).sort
    end

    reloaded = PostedLedger.new(File.join(@tmp, "posted.yml"))
    assert_equal "111.222", reloaded.entries[PAGE]["slack:general"]
    assert_equal "333.444", reloaded.entries[PAGE]["slack:random"]
  end

  def test_posts_every_pending_page
    write_page("2099-06-02-the-rayback")
    write_page("2099-06-09-the-rayback")

    with_platforms([PostResult.success(:mastodon)]) do
      capture_io { scan }

      assert ledger.posted?("2099-06-02-the-rayback", :mastodon)
      assert ledger.posted?("2099-06-09-the-rayback", :mastodon)
    end
  end

  def test_skips_pages_whose_meetup_already_happened
    write_page("2026-08-19-the-rayback", meeting_date: "2026-08-19")

    called = false
    stub = ->(_message, platforms:) { called = true }

    SocialMediaServiceManager.stub(:post_to_all, stub) do
      capture_io { scan(now: Time.now) }
    end

    refute called
    refute ledger.posted?("2026-08-19-the-rayback", :mastodon)
  end

  def test_skips_pages_without_a_social_post
    File.write(File.join(@events, "2099-06-02-the-rayback.md"), <<~PAGE)
      ---
      title: The Rayback
      meeting_date: #{TOMORROW}
      ---

      Body.
    PAGE

    called = false
    stub = ->(_message, platforms:) { called = true }

    SocialMediaServiceManager.stub(:post_to_all, stub) do
      capture_io { scan }
    end

    refute called
  end

  def test_posts_regular_meetup_just_before_meetup_day_begins_in_denver
    page = "2026-12-30-the-rayback"
    write_page(page, meeting_date: MountainTime.on("2026-12-30"))
    now = (MountainTime.on("2026-12-30", hour: 0) - 1).getutc

    with_platforms([PostResult.success(:mastodon)]) do
      capture_io { scan(now: now) }
    end

    assert ledger.posted?(page, :mastodon)
  end

  def test_skips_regular_meetup_once_meetup_day_begins_in_denver
    write_page("2026-12-30-the-rayback", meeting_date: MountainTime.on("2026-12-30"))
    called = false
    stub = ->(_message, platforms:) { called = true }

    SocialMediaServiceManager.stub(:post_to_all, stub) do
      capture_io { scan(now: MountainTime.on("2026-12-30", hour: 0)) }
    end

    refute called
  end

  def test_regular_meetup_cutoff_handles_daylight_saving_time
    meeting_date = MountainTime.on("2026-03-11")
    cutoff = MountainTime.on("2026-03-11", hour: 0)
    assert_equal(-6 * 3600, cutoff.utc_offset)

    refute PublishSocialPost.past?(meeting_date, now: cutoff - 1)
    assert PublishSocialPost.past?(meeting_date, now: cutoff)
  end

  def test_regular_meetup_cutoff_accepts_date_only_meeting_dates
    meeting_date = Date.new(2026, 12, 30)
    cutoff = MountainTime.on("2026-12-30", hour: 0)

    refute PublishSocialPost.past?(meeting_date, now: cutoff - 1)
    assert PublishSocialPost.past?(meeting_date, now: cutoff)
  end

  def test_posts_cancellation_during_meetup_day
    page = "2026-12-30-the-rayback"
    write_page(page, meeting_date: MountainTime.on("2026-12-30"), cancelled: true, message: "No meetup this week")

    with_platforms([PostResult.success(:mastodon)]) do
      capture_io { scan(now: MountainTime.on("2026-12-30", hour: 20)) }
    end

    assert ledger.posted?("#{page}:cancelled", :mastodon)
  end

  def test_skips_cancellation_once_next_day_begins
    write_page(
      "2026-12-30-the-rayback",
      meeting_date: MountainTime.on("2026-12-30"),
      cancelled: true,
      message: "No meetup this week"
    )
    called = false
    stub = ->(_message, platforms:) { called = true }

    SocialMediaServiceManager.stub(:post_to_all, stub) do
      capture_io { scan(now: MountainTime.on("2026-12-31", hour: 0)) }
    end

    refute called
  end

  def test_keeps_going_after_one_page_fails
    write_page("2099-06-02-the-rayback", message: "June 2 meetup")
    write_page("2099-06-09-the-rayback", message: "June 9 meetup")

    results = lambda do |message, platforms:|
      message.include?("June 2") ? [PostResult.failure(:mastodon, "boom")] : [PostResult.success(:mastodon)]
    end

    SocialMediaServiceManager.stub(:post_to_all, results) do
      capture_io { assert_raises(SystemExit) { scan } }
    end

    assert ledger.posted?("2099-06-09-the-rayback", :mastodon)
    refute ledger.posted?("2099-06-02-the-rayback", :mastodon)
  end

  def test_cancellation_posts_under_its_own_ledger_key_even_if_event_was_announced
    page = "2027-01-06-the-rayback"
    write_page(page, cancelled: true, message: "No meetup this week")
    ledger.record(page: page, platform: :mastodon, ref: "https://example/1")
    ledger.record(page: page, platform: :"slack:general", ref: "123.456")
    results = [
      PostResult.success(:mastodon, ref: "https://example/2"),
      PostResult.success(:"slack:general", ref: "789.012")
    ]

    with_platforms(results) do |asked|
      capture_io { scan }

      assert_equal %w[mastodon slack:general], asked.call[:platforms].map(&:to_s).sort
    end

    reloaded = PostedLedger.new(File.join(@tmp, "posted.yml"))
    assert_equal "https://example/2", reloaded.entries["#{page}:cancelled"]["mastodon"]
    assert_equal "789.012", reloaded.entries["#{page}:cancelled"]["slack:general"]
    assert_equal "https://example/1", reloaded.entries[page]["mastodon"]
  end

  def test_cancellation_is_skipped_once_recorded
    page = "2027-01-06-the-rayback"
    write_page(page, cancelled: true, message: "No meetup this week")
    ledger.record(page: "#{page}:cancelled", platform: :mastodon, ref: "https://example/2")
    ledger.record(page: "#{page}:cancelled", platform: :"slack:general", ref: "789.012")

    called = false
    stub = ->(_message, platforms:) { called = true }

    SocialMediaServiceManager.stub(:post_to_all, stub) do
      capture_io { scan }
    end

    refute called
  end

  def test_publish_file_uses_the_cancelled_ledger_key
    page = "2027-01-06-the-rayback"
    path = File.join(@events, "#{page}.md")
    write_page(page, cancelled: true, message: "No meetup this week")

    with_platforms([PostResult.success(:mastodon, ref: "https://example/2")]) do
      capture_io { PublishSocialPost.call([path], ledger: ledger) }
    end

    assert ledger.posted?("#{page}:cancelled", :mastodon)
  end
end
