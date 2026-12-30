# frozen_string_literal: true

require_relative "../test_helper"
require "tmpdir"
require "fileutils"
require_relative "../../script/lib/posted_ledger"

class PostedLedgerTest < Minitest::Test
  def setup
    @tmp = Dir.mktmpdir
    @path = File.join(@tmp, "posted.yml")
  end

  def teardown
    FileUtils.remove_entry(@tmp)
  end

  def test_starts_empty_when_the_file_is_missing
    assert_empty PostedLedger.new(@path).entries
  end

  def test_treats_a_blank_document_as_empty
    File.write(@path, "# nothing yet\n{}\n")

    assert_empty PostedLedger.new(@path).entries
  end

  def test_nothing_is_posted_before_anything_is_recorded
    refute PostedLedger.new(@path).posted?("2026-08-19-the-rayback", :mastodon)
  end

  def test_record_marks_the_platform_and_persists_it
    ledger = PostedLedger.new(@path)
    ledger.record(page: "2026-08-19-the-rayback", platform: :mastodon, ref: "https://example/1")

    reloaded = PostedLedger.new(@path)
    assert reloaded.posted?("2026-08-19-the-rayback", :mastodon)
    assert_equal "https://example/1", reloaded.entries["2026-08-19-the-rayback"]["mastodon"]
  end

  def test_records_without_a_reference_still_count_as_posted
    ledger = PostedLedger.new(@path)
    ledger.record(page: "2026-08-19-the-rayback", platform: :slack, ref: nil)

    assert PostedLedger.new(@path).posted?("2026-08-19-the-rayback", :slack)
  end

  def test_platforms_are_tracked_independently
    ledger = PostedLedger.new(@path)
    ledger.record(page: "2026-08-19-the-rayback", platform: :mastodon, ref: "https://example/1")

    assert ledger.posted?("2026-08-19-the-rayback", :mastodon)
    refute ledger.posted?("2026-08-19-the-rayback", :slack)
  end

  def test_pages_are_tracked_independently
    ledger = PostedLedger.new(@path)
    ledger.record(page: "2026-08-19-the-rayback", platform: :mastodon, ref: "https://example/1")

    refute ledger.posted?("2026-08-26-the-rayback", :mastodon)
  end

  def test_keeps_slack_channel_references
    ledger = PostedLedger.new(@path)
    ledger.record(page: "2026-08-19-the-rayback", platform: :"slack:general", ref: "123.456")

    reloaded = PostedLedger.new(@path)
    assert reloaded.posted?("2026-08-19-the-rayback", :"slack:general")
    assert_equal "123.456", reloaded.entries["2026-08-19-the-rayback"]["slack:general"]
  end

  def test_writes_keys_in_a_stable_order
    ledger = PostedLedger.new(@path)
    ledger.record(page: "2026-08-26-the-rayback", platform: :"slack:random", ref: "2")
    ledger.record(page: "2026-08-26-the-rayback", platform: :"slack:general", ref: "1")
    ledger.record(page: "2026-08-19-the-rayback", platform: :mastodon, ref: "https://example/1")

    written = File.read(@path)
    assert_operator written.index("2026-08-19-the-rayback"), :<, written.index("2026-08-26-the-rayback")
    assert_operator written.index("general"), :<, written.index("random")
  end

  def test_record_keeps_the_header_comment
    ledger = PostedLedger.new(@path)
    ledger.record(page: "2026-08-19-the-rayback", platform: :mastodon, ref: "https://example/1")

    first_line = File.readlines(@path).first
    assert_equal "# Page basename => platform => reference. Written by publish_social_post.rb.\n", first_line
  end
end
