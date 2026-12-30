# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../script/lib/mountain_time"

class MountainTimeTest < Minitest::Test
  def test_summer_dates_use_mountain_daylight_time
    assert_equal(-6 * 3600, MountainTime.on("2026-08-19").utc_offset)
  end

  def test_winter_dates_use_mountain_standard_time
    assert_equal(-7 * 3600, MountainTime.on("2026-12-09").utc_offset)
  end

  def test_keeps_the_eight_am_wall_clock_time
    assert_equal "08:00", MountainTime.on("2026-12-09").strftime("%H:%M")
    assert_equal "08:00", MountainTime.on("2026-08-19").strftime("%H:%M")
  end

  def test_honours_the_same_wall_clock_across_the_dst_change
    before = MountainTime.on("2026-02-25")
    after = MountainTime.on("2026-03-11")

    assert_equal "08:00", before.strftime("%H:%M")
    assert_equal "08:00", after.strftime("%H:%M")
    refute_equal before.utc_offset, after.utc_offset
  end

  def test_reads_back_from_yaml_as_a_time_the_layout_can_format
    yaml = {"meeting_date" => MountainTime.on("2026-12-09")}.to_yaml
    loaded = YAML.unsafe_load(yaml)["meeting_date"]

    assert_instance_of Time, loaded
    assert_equal(-7 * 3600, loaded.utc_offset)
    assert_equal " 8:00 AM", loaded.strftime("%l:%M %p")
  end

  def test_denver_date_keeps_a_date_value
    assert_equal Date.new(2026, 12, 30), MountainTime.denver_date(Date.new(2026, 12, 30))
  end

  def test_denver_date_uses_the_denver_day_for_a_mountain_time
    assert_equal Date.new(2026, 12, 30), MountainTime.denver_date(MountainTime.on("2026-12-30"))
  end

  def test_denver_date_converts_times_from_other_zones
    time = Time.utc(2026, 12, 31, 2)

    assert_equal Date.new(2026, 12, 30), MountainTime.denver_date(time)
  end

  def test_denver_date_respects_mountain_daylight_time
    time = Time.utc(2026, 8, 20, 5)

    assert_equal Date.new(2026, 8, 19), MountainTime.denver_date(time)
  end
end
