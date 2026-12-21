require "test_helper"

class CalendarSyncTest < ActiveSupport::TestCase
  setup do
    @smiths = households(:smiths)
    @smiths.update!(time_zone: "Central Time (US & Canada)")
    @member = users(:member)
    @big = @smiths.locations.create!(name: "Big house", kind: "house")
    @church = @smiths.locations.create!(name: "First Church", kind: "other")
    @ics = file_fixture("calendar.ics").read
    Ical::Fetch.transport = ->(_url) { @ics }
    @now = Time.find_zone("Central Time (US & Canada)").local(2026, 3, 1, 9)
    @feed = CalendarFeed.create!(household: @smiths, user: @member, url: "https://calendar.example.com/secret.ics", availability: "text")
  end

  teardown { Ical::Fetch.transport = nil }

  def sync
    travel_to(@now) { @feed.sync!(now: @now) }
  end

  def series(uid) = @feed.series.find_by!(uid: uid)

  # Changes apply to dates from today on: today being the test's.
  def refresh(record)
    travel_to(@now) { record.refresh_tasks! }
  end

  test "copies every timed date for its owner, quietly, and remembers each event" do
    assert_no_difference -> { ActionMailer::Base.deliveries.size } do
      assert sync
    end
    tasks = @feed.upcoming_tasks(@now)
    assert_equal 20, tasks.count, "7 church, 9 stand-ups, the dentist, focus time and 2 book clubs; no vacation"
    assert tasks.all? { |task| task.people == [ @member ] && task.created_by == @member && task.calendar? }
    assert_equal "Family", @feed.reload.name
    assert_equal @now, @feed.last_synced_at
    assert_nil @feed.last_error
    assert_nil @feed.warning

    assert series("church@test").repeats?
    assert_not series("dentist@test").repeats?
    assert_equal "First Church, 123 Main St, Tulsa, OK", series("church@test").calendar_place
  end

  test "places: a household location by name or by part of an address, typed places otherwise, never links or phone numbers" do
    sync
    church = series("church@test").tasks.order(:starts_at)
    assert_equal [ @church ], church.map(&:location).uniq, "\"First Church, 123 Main St\" names First Church"
    assert_equal @big, series("club@test").tasks.first.location
    assert_nil series("standup@test").tasks.first.place, "a Zoom link isn't a place"
    assert_nil series("dentist@test").tasks.first.place, "nor a phone number"

    @church.archive!
    refresh(@feed)
    assert_equal "First Church, 123 Main St, Tulsa, OK", series("church@test").upcoming_tasks(@now).first.place, "the address, once it's not a location"
  end

  test "availability: the feed's, Free to call when the calendar shows free, private when it says so" do
    sync
    assert_equal %w[text], series("church@test").tasks.distinct.pluck(:availability)
    assert_equal "free", series("focus@test").tasks.sole.availability
    assert series("dentist@test").tasks.sole.private?
    assert_not series("church@test").tasks.first.private?

    @feed.update!(availability: "busy", private: true)
    refresh(@feed)
    assert_equal %w[busy], series("church@test").tasks.distinct.pluck(:availability)
    assert series("church@test").tasks.all?(&:private?)
  end

  test "a choice for one event holds for every date of it, and the next sync keeps it" do
    sync
    church = series("church@test")
    church.update!(availability: "busy", location: @big)
    refresh(church)
    assert_equal [ [ "busy", @big.id ] ], church.tasks.distinct.pluck(:availability, :location_id)

    sync
    assert_equal 7, church.tasks.count
    assert_equal [ [ "busy", @big.id ] ], church.tasks.distinct.pluck(:availability, :location_id)
  end

  test "syncing again updates in place: same tasks, their statuses kept, changed times followed" do
    sync
    dentist = series("dentist@test").tasks.sole
    dentist.cancel!
    ids = @feed.upcoming_tasks(@now).ids.sort

    @ics = @ics.sub("DTSTART:20260303T200000Z\nDTEND:20260303T210000Z", "DTSTART:20260303T210000Z\nDTEND:20260303T220000Z")
    sync
    assert_equal ids, @feed.upcoming_tasks(@now).ids.sort
    assert dentist.reload.undone?
    assert_equal 15, dentist.starts_at.in_time_zone("Central Time (US & Canada)").hour
  end

  test "dates the calendar dropped come off; earlier days stay as history" do
    sync
    past = series("church@test").tasks.order(:starts_at).first
    @now += 1.week # March 8
    @ics = @ics.sub("RRULE:FREQ=MONTHLY;BYDAY=1TH\n", "") # book club: March 5 only, which is past now
    @ics = @ics.sub(/BEGIN:VEVENT\nUID:dentist@test.*?END:VEVENT\n/m, "")
    sync
    assert Task.exists?(past.id), "March 1's church is history"
    assert_equal 1, series("club@test").tasks.count, "March 5's book club stays; April's is gone"
    assert_equal 1, series("dentist@test").tasks.count, "the dentist on the 3rd is past, so it stays"
  end

  test "hidden: its dates come off and don't come back" do
    sync
    church = series("church@test")
    church.update!(hidden: true)
    refresh(church)
    assert_equal 0, church.upcoming_tasks(@now).count
    sync
    assert_equal 0, church.upcoming_tasks(@now).count
  end

  test "a feed it can't fetch or read keeps its copies and says why" do
    sync
    Ical::Fetch.transport = ->(_url) { raise Ical::Error, "calendar.example.com says that calendar link doesn't work." }
    assert_not sync
    assert_match(/doesn't work/, @feed.reload.last_error)
    assert_equal 20, @feed.upcoming_tasks(@now).count

    Ical::Fetch.transport = ->(_url) { "<html>Please sign in</html>" }
    assert_not sync
    assert_equal "That isn't a calendar.", @feed.reload.last_error
  end

  test "a rule it can't follow shows its first date and a warning" do
    @ics = @ics.sub("RRULE:FREQ=WEEKLY;BYDAY=SU", "RRULE:FREQ=HOURLY")
    sync
    assert_match(/1 repeating event uses a rule/, @feed.reload.warning)
  end

  test "removing a feed takes its coming events off and leaves the past" do
    sync
    past = series("church@test").tasks.order(:starts_at).first
    travel_to(@now + 1.week) { @feed.destroy }
    assert_nil past.reload.calendar_series_id
    assert_equal [ past ], Task.where(title: "Church").to_a
  end

  test "event reminders skip calendar copies: the calendar app reminds" do
    sync
    assert_no_difference -> { ReminderSent.count } do
      ReminderJob.perform_now(Time.find_zone("Central Time (US & Canada)").local(2026, 3, 2, 7, 50))
    end
  end

  test "the address is encrypted and the job syncs every member's feed" do
    raw = CalendarFeed.connection.select_value("SELECT url FROM calendar_feeds WHERE id = #{@feed.id}")
    assert_no_match(/secret\.ics/, raw)
    travel_to(@now) { CalendarSyncJob.perform_now(@now) }
    assert_equal 20, @feed.upcoming_tasks(@now).count
  end

  test "while an event at a place that isn't a location is on, its owner is off property with the place as the note" do
    sync
    church = series("church@test").tasks.order(:starts_at).first
    tick = ->(at) { travel_to(at) { ScheduleTickJob.perform_now(at) } }
    reports = -> { LocationReport.where(subject: @member) }

    tick.(church.starts_at + 5.minutes)
    assert_empty reports.(), "First Church is one of the household's places: they're there, not off property"

    @church.archive!
    refresh(@feed)
    church.reload
    tick.(church.starts_at - 1.minute)
    assert_empty reports.(), "not before it starts"

    tick.(church.starts_at + 1.minute)
    report = reports.().sole
    assert report.off_property?
    assert_equal "First Church, 123 Main St, Tulsa, OK", report.comment
    assert_equal @member, report.reported_by
    tick.(church.starts_at + 2.minutes)
    assert_equal 1, reports.().count, "once"

    later = series("church@test").tasks.order(:starts_at).second
    LocationReport.create!(household: @smiths, subject: @member, reported_by: @member, location: @big,
                           created_at: later.starts_at + 1.minute)
    tick.(later.starts_at + 2.minutes)
    assert_equal @big, reports.().order(:id).last.location, "saying where they are since it started wins"

    third = series("church@test").tasks.order(:starts_at).third
    third.update!(private: true)
    tick.(third.starts_at + 1.minute)
    assert_equal @big, reports.().order(:id).last.location, "a private event says nothing"
  end

  test "when an event at a place that isn't a location is over, its owner is back where they were" do
    @church.archive!
    sync
    first, second, third, fourth = series("church@test").tasks.order(:starts_at).first(4)
    tick = ->(at) { travel_to(at) { ScheduleTickJob.perform_now(at) } }
    latest = -> { LocationReport.latest_for(@smiths, "User", [ @member.id ])[@member.id] }
    section = ->(at) { travel_to(at) { @smiths.member_statuses(at)[@member.id] } }

    home = LocationReport.create!(household: @smiths, subject: @member, reported_by: @member, location: @big,
                                  comment: "In the shop", created_at: first.starts_at - 1.hour)
    tick.(first.starts_at + 1.minute)
    assert latest.().off_property?
    tick.(first.ends_at - 1.minute)
    assert latest.().off_property?, "until it ends"
    tick.(first.ends_at)
    assert_equal home, latest.(), "the report from before it, note and all"
    status = section.(first.ends_at)
    assert_equal @big, status[:location].location
    assert_nil status[:away]

    tick.(second.starts_at + 1.minute)
    yard = LocationReport.create!(household: @smiths, subject: @member, reported_by: @member,
                                  location: @smiths.locations.create!(name: "Yard", kind: "yard"), created_at: second.starts_at + 5.minutes)
    tick.(second.ends_at)
    assert_equal yard, latest.(), "saying where they are during it still holds after"

    tick.(third.starts_at + 1.minute)
    assert latest.().off_property?
    third.update!(status: :undone)
    tick.(third.starts_at + 2.minutes)
    assert_equal yard, latest.(), "skipped partway"

    tick.(fourth.starts_at + 1.minute)
    assert latest.().off_property?
    fourth.destroy!
    assert_equal yard, latest.(), "dropped from the calendar partway"
  end
end
