# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"
require "fileutils"
require_relative "../script/generate_event"

class GenerateEventSelectionTest < Minitest::Test
  def setup
    @tmp_dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@tmp_dir)
  end

  def test_find_event_for_date_matches_on_exact_date
    events = [
      {"date" => "2026-08-19", "location" => "The Rayback"},
      {"date" => "2026-08-26", "location" => "The Rayback"}
    ]

    assert_equal "The Rayback", find_event_for_date(events, "2026-08-26")["location"]
  end

  def test_find_event_for_date_returns_nil_when_no_entry_matches
    events = [{"date" => "2026-08-19", "location" => "The Rayback"}]

    assert_nil find_event_for_date(events, "2026-08-26")
  end

  def test_missing_week_exits_non_zero_and_names_the_date
    assert_output(nil, /2027-06-02.*events\.yml/) do
      error = assert_raises(SystemExit) { missing_week!("2027-06-02") }
      assert_equal 1, error.status
    end
  end

  def test_warns_when_the_schedule_ends_inside_the_horizon
    events = [{"date" => "2026-12-30", "location" => "The Rayback"}]

    assert_output(nil, /ends 2026-12-30/) do
      warning = warn_if_schedule_ends_soon(events, today: Date.new(2026, 12, 12))
      assert_match(/generate_wednesdays\.rb --weeks=52/, warning)
    end
  end

  def test_stays_quiet_while_the_schedule_reaches_past_the_horizon
    events = [{"date" => "2027-12-29", "location" => "The Rayback"}]

    assert_silent do
      assert_nil warn_if_schedule_ends_soon(events, today: Date.new(2026, 12, 12))
    end
  end

  def test_annotates_the_run_in_github_actions
    events = [{"date" => "2026-12-30", "location" => "The Rayback"}]
    output = nil

    with_env("GITHUB_ACTIONS" => "true") do
      assert_output(/::warning::.*2026-12-30/, nil) do
        output = warn_if_schedule_ends_soon(events, today: Date.new(2026, 12, 12))
      end
    end

    assert_match(/ends 2026-12-30/, output)
  end

  def test_validate_event_dates_accepts_well_formed_iso8601_dates
    events = [{"date" => "2026-08-19", "location" => "The Rayback"}]

    validate_event_dates!(events)
  end

  def test_validate_event_dates_raises_on_unpadded_date
    events = [{"date" => "2026-8-19", "location" => "The Rayback"}]

    error = assert_raises(RuntimeError) { validate_event_dates!(events) }
    assert_includes error.message, "2026-8-19"
    assert_includes error.message, "The Rayback"
  end

  def test_validate_event_dates_raises_on_non_iso_format
    events = [{"date" => "08/19/2026", "location" => "The Rayback"}]

    error = assert_raises(RuntimeError) { validate_event_dates!(events) }
    assert_includes error.message, "08/19/2026"
  end

  def test_validate_event_dates_raises_on_missing_date
    events = [{"location" => "The Rayback"}]

    error = assert_raises(RuntimeError) { validate_event_dates!(events) }
    assert_includes error.message, "The Rayback"
  end
end

class GenerateEventSkipTest < Minitest::Test
  def test_page_title_for_skip_entry_includes_reason
    title = page_title({"skip" => true, "location" => "The Rayback", "reason" => "Thanksgiving"})

    assert_equal "No Meetup This Week (Thanksgiving)", title
  end

  def test_page_title_for_skip_entry_without_reason
    title = page_title({"skip" => true, "location" => "The Rayback"})

    assert_equal "No Meetup This Week", title
  end

  def test_page_title_for_normal_entry_is_the_location
    title = page_title({"location" => "The Rayback"})

    assert_equal "The Rayback", title
  end
end

class GenerateEventWriteTest < Minitest::Test
  def written(entry)
    Dir.mktmpdir do |dir|
      path = write_event_file(entry, "body", events_dir: dir)
      File.read(path)
    end
  end

  def written_frontmatter(entry)
    Dir.mktmpdir do |dir|
      path = write_event_file(entry, "body", events_dir: dir)
      Frontmatter.read(path).first
    end
  end

  def test_winter_meeting_date_uses_mountain_standard_time
    content = written({"date" => "2026-12-09", "location" => "The Rayback"})

    assert_includes content, "meeting_date: 2026-12-09 08:00:00"
    assert_includes content, "-07:00"
  end

  def test_summer_meeting_date_uses_mountain_daylight_time
    content = written({"date" => "2026-08-19", "location" => "The Rayback"})

    assert_includes content, "meeting_date: 2026-08-19 08:00:00"
    assert_includes content, "-06:00"
  end

  def test_skip_entry_is_marked_cancelled_with_its_reason
    content = written({
      "date" => "2026-12-30",
      "location" => "The Rayback",
      "skip" => true,
      "reason" => "New Year's week"
    })

    assert_includes content, "cancelled: true"
    assert_includes content, "cancellation_reason: New Year's week"
  end

  def test_skip_entry_without_a_reason_is_still_marked_cancelled
    content = written({"date" => "2026-12-30", "location" => "The Rayback", "skip" => true})

    assert_includes content, "cancelled: true"
    refute_includes content, "cancellation_reason"
  end

  def test_normal_entry_is_not_marked_cancelled
    content = written({"date" => "2026-12-09", "location" => "The Rayback"})

    refute_includes content, "cancelled:"
    refute_includes content, "cancellation_reason"
  end

  def test_permalink_uses_meeting_date_and_location_slug
    frontmatter = written_frontmatter({"date" => "2027-01-06", "location" => "The Rayback"})

    assert_equal "/events/2027/01/06/the-rayback/", frontmatter["permalink"]
  end

  def test_permalink_slugifies_multiword_location_names
    frontmatter = written_frontmatter({"date" => "2024-10-06", "location" => "Sanitas Brewing Company"})

    assert_equal "/events/2024/10/06/sanitas-brewing-company/", frontmatter["permalink"]
  end
end

class GenerateEventBuildInputTest < Minitest::Test
  def locations
    {"The Rayback" => {"website" => "https://www.therayback.com/"}}
  end

  def test_build_event_details_marks_skip_entries_as_cancelled_with_their_reason
    entry = {"date" => "2026-12-30", "location" => "The Rayback", "skip" => true, "reason" => "New Year's week"}

    input = build_event_details(entry, locations)

    assert_predicate input, :cancelled?
    assert_equal "New Year's week", input.cancellation_reason
  end

  def test_build_event_details_for_a_normal_entry_is_not_cancelled
    entry = {"date" => "2026-08-19", "location" => "The Rayback"}

    input = build_event_details(entry, locations)

    refute_predicate input, :cancelled?
  end

  def test_build_event_details_skips_webcal_lookup_for_a_cancelled_entry
    entry = {"date" => "2026-12-30", "location" => "The Rayback", "skip" => true}
    locations_with_webcal = {
      "The Rayback" => {"website" => "https://www.therayback.com/", "webcal" => "webcal://example.com/feed.ics"}
    }

    breakfast, lunch = build_event_details(entry, locations_with_webcal).found_events

    refute_predicate breakfast, :found?
    refute_predicate lunch, :found?
  end

  def test_build_event_details_continues_when_the_webcal_feed_errors
    entry = {"date" => "2026-08-19", "location" => "The Rayback"}
    locations_with_webcal = {
      "The Rayback" => {"website" => "https://www.therayback.com/", "webcal" => "webcal://example.com/feed.ics"}
    }
    stub_request(:get, "https://example.com/feed.ics").to_return(status: 500)

    input = nil
    log = capture_log { input = build_event_details(entry, locations_with_webcal) }

    breakfast, lunch = input.found_events
    refute_predicate breakfast, :found?
    refute_predicate lunch, :found?
    assert_match(/WARN.*webcal lookup failed/, log)
  end

  def test_build_event_details_continues_when_the_webcal_feed_is_unparseable
    entry = {"date" => "2026-08-19", "location" => "The Rayback"}
    locations_with_webcal = {
      "The Rayback" => {"website" => "https://www.therayback.com/", "webcal" => "webcal://example.com/feed.ics"}
    }
    stub_request(:get, "https://example.com/feed.ics").to_return(status: 200, body: "<html>not a calendar</html>")

    input = nil
    log = capture_log { input = build_event_details(entry, locations_with_webcal) }

    breakfast, lunch = input.found_events
    refute_predicate breakfast, :found?
    refute_predicate lunch, :found?
    assert_match(/WARN.*webcal lookup failed/, log)
  end
end

class GenerateEventExistingPageTest < Minitest::Test
  NORMAL_ENTRY = {"date" => "2027-01-06", "location" => "The Rayback"}
  SKIP_ENTRY = {"date" => "2027-01-06", "location" => "The Rayback", "skip" => true, "reason" => "Snow"}

  def setup
    @tmp_dir = Dir.mktmpdir
    @output_path = File.join(@tmp_dir, "github_output")
  end

  def teardown
    FileUtils.remove_entry(@tmp_dir)
  end

  def write_page(entry)
    write_event_file(entry, "body", events_dir: @tmp_dir)
  end

  def test_existing_page_outputs_event_file_and_date_for_reruns
    path = write_page(NORMAL_ENTRY)
    complete = nil
    out = nil

    with_env("GITHUB_OUTPUT" => @output_path) do
      out, = capture_io { complete = existing_page_complete?(path, NORMAL_ENTRY, NORMAL_ENTRY["date"]) }
    end

    assert complete
    assert_includes out, "already exists"
    assert_equal "event_file=#{path}\nevent_date=2027-01-06\n", File.read(@output_path)
  end

  def test_existing_page_for_a_cancelled_entry_is_rewritten
    path = write_page(NORMAL_ENTRY)
    complete = nil

    with_env("GITHUB_OUTPUT" => @output_path) do
      capture_io { complete = existing_page_complete?(path, SKIP_ENTRY, SKIP_ENTRY["date"]) }
    end

    refute complete
    refute File.exist?(@output_path)
  end

  def test_already_cancelled_page_is_left_alone
    path = write_page(SKIP_ENTRY)
    original = File.read(path)
    complete = nil

    with_env("GITHUB_OUTPUT" => @output_path) do
      capture_io { complete = existing_page_complete?(path, SKIP_ENTRY, SKIP_ENTRY["date"]) }
    end

    assert complete
    assert_equal original, File.read(path)
    assert_equal "event_file=#{path}\nevent_date=2027-01-06\n", File.read(@output_path)
  end

  def test_missing_page_is_not_treated_as_complete
    path = File.join(@tmp_dir, "2027-01-06-the-rayback.md")
    complete = nil

    with_env("GITHUB_OUTPUT" => @output_path) do
      complete = existing_page_complete?(path, NORMAL_ENTRY, NORMAL_ENTRY["date"])
    end

    refute complete
    refute File.exist?(@output_path)
  end

  def test_write_github_output_is_a_noop_outside_github_actions
    with_env("GITHUB_OUTPUT" => nil) do
      assert_nil write_github_output("/tmp/page.md", "2027-01-06")
    end
  end
end
