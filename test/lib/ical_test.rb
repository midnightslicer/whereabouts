require "test_helper"

class IcalTest < ActiveSupport::TestCase
  CHICAGO = ActiveSupport::TimeZone["America/Chicago"]

  setup do
    @calendar = Ical::Parser.parse(file_fixture("calendar.ics").read, default_zone: ActiveSupport::TimeZone["UTC"])
    @now = CHICAGO.local(2026, 3, 1, 9)
  end

  def dates(uid, to: @now + 8.weeks)
    Ical::Occurrences.new(@calendar).between(@now.beginning_of_day, to).select { |date| date.uid == uid }
  end

  test "reads the calendar's name and zone, and only its events (not their alarms or time zone rules)" do
    assert_equal "Family", @calendar.name
    assert_equal "America/Chicago", @calendar.zone.tzinfo.name
    assert_equal 8, @calendar.events.size
    assert_nil @calendar.events.first["ACTION"]
  end

  test "unfolds lines and unescapes text" do
    focus = @calendar.events.find { |event| event.uid == "focus@test" }
    assert_equal "Focus time with a very long title that goes on and on across a folded line", focus.summary
    church = @calendar.events.find { |event| event.uid == "church@test" && event.recurrence_id.nil? }
    assert_equal "First Church, 123 Main St\nTulsa, OK", church.location
  end

  test "reads CRLF line endings and quoted parameters that hold : and ;" do
    property = Ical::Parser.property('ATTENDEE;CN="Smith; Jo: Esq";ROLE=REQ-PARTICIPANT:mailto:jo@example.com')
    assert_equal "Smith; Jo: Esq", property.params["CN"]
    assert_equal "mailto:jo@example.com", property.value
    calendar = Ical::Parser.parse("BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:a\r\nSUMMARY:Hi\r\n there\r\nDTSTART:20260301T100000Z\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
    assert_equal "Hithere", calendar.events.first.summary
  end

  test "refuses what isn't a calendar" do
    assert_raises(Ical::Error) { Ical::Parser.parse("<html>Sign in</html>") }
  end

  test "a weekly event keeps its local time across daylight saving, skips EXDATEs and shows a moved date in its new place" do
    church = dates("church@test")
    starts = church.map { |date| date.starts_at.in_time_zone(CHICAGO) }
    assert_equal [ [ 3, 1 ], [ 3, 8 ], [ 3, 22 ], [ 3, 29 ], [ 4, 5 ], [ 4, 12 ], [ 4, 19 ] ], starts.map { |time| [ time.month, time.day ] }
    assert_equal [ 10, 10, 8, 10, 10, 10, 10 ], starts.map(&:hour), "10 AM before and after March 8; the 22nd was moved to 8"
    assert_equal "-06:00", starts[0].formatted_offset
    assert_equal "-05:00", starts[1].formatted_offset
    moved = church[2]
    assert_equal "Church (Easter practice)", moved.event.summary
    assert_equal CHICAGO.local(2026, 3, 22, 10).to_i, moved.key, "a moved date keeps the date it replaced as its key"
    assert church.all?(&:repeats)
    assert_equal 90.minutes, church.first.ends_at - church.first.starts_at
  end

  test "COUNT, DURATION, Windows zone names and cancelled dates" do
    standup = dates("standup@test")
    days = standup.map { |date| date.starts_at.in_time_zone(CHICAGO) }
    assert_equal [ 2, 3, 5, 6, 9, 10, 11, 12, 13 ], days.map(&:day), "ten weekdays, less the cancelled 4th"
    assert days.all? { |time| time.hour == 8 }, "9 AM Eastern is 8 AM Central"
    assert_equal 15.minutes, standup.first.ends_at - standup.first.starts_at
  end

  test "monthly on the first Thursday, UTC times, private and free events" do
    assert_equal [ [ 3, 5 ], [ 4, 2 ] ], dates("club@test").map { |date| [ date.starts_at.month, date.starts_at.day ] }
    dentist = dates("dentist@test").sole
    assert_equal CHICAGO.local(2026, 3, 3, 14), dentist.starts_at
    assert dentist.event.private?
    assert dates("focus@test").sole.event.transparent?
  end

  test "all-day events are marked so, from midnight on the calendar's clock" do
    vacation = dates("vacation@test").sole
    assert vacation.all_day
    assert_equal 3.days, vacation.ends_at - vacation.starts_at
  end

  test "only dates overlapping the window, and an event in progress counts" do
    @now = CHICAGO.local(2026, 3, 1, 11)
    church = Ical::Occurrences.new(@calendar).between(@now, @now + 8.weeks).select { |date| date.uid == "church@test" }
    assert_equal CHICAGO.local(2026, 3, 1, 10), church.first.starts_at, "the 10–11:30 one on March 1 is still on at 11"
    assert_equal CHICAGO.local(2026, 4, 26, 10), church.last.starts_at, "and April 26 at 10 starts before the window ends at 11"
    @now = CHICAGO.local(2026, 3, 1, 12)
    assert_not Ical::Occurrences.new(@calendar).between(@now, @now + 1.day).any? { |date| date.uid == "church@test" }, "over by noon"
  end

  test "a rule more often than daily, or one rrule can't read, shows its first date only" do
    calendar = Ical::Parser.parse(<<~ICS)
      BEGIN:VCALENDAR
      BEGIN:VEVENT
      UID:pings
      DTSTART:20260301T150000Z
      RRULE:FREQ=MINUTELY
      END:VEVENT
      BEGIN:VEVENT
      UID:broken
      DTSTART:20260301T160000Z
      RRULE:FREQ=WEEKLY;INTERVAL=0
      END:VEVENT
      END:VCALENDAR
    ICS
    expander = Ical::Occurrences.new(calendar)
    found = expander.between(Time.utc(2026, 3, 1), Time.utc(2026, 4, 1))
    assert_equal %w[pings broken], found.map(&:uid)
    assert_equal %w[pings broken], expander.unrepeatable
  end

  test "zone names: IANA, Rails, Windows and paths" do
    assert_equal "America/Chicago", Ical.zone_named("America/Chicago").tzinfo.name
    assert_equal "America/Chicago", Ical.zone_named("Central Time (US & Canada)").tzinfo.name
    assert_equal "America/New_York", Ical.zone_named("Eastern Standard Time").tzinfo.name
    assert_equal "America/Denver", Ical.zone_named("/mozilla.org/20050126_1/America/Denver").tzinfo.name
    assert_nil Ical.zone_named("Mars Standard Time")
  end

  test "fetch: webcal is https, and only links it can fetch" do
    assert_equal "https://calendar.example.com/a.ics", Ical::Fetch.normalize(" webcal://calendar.example.com/a.ics ")
    assert_nil Ical::Fetch.normalize("ftp://example.com/a.ics")
    assert_nil Ical::Fetch.normalize("https://me:secret@example.com/a.ics")
    assert_nil Ical::Fetch.normalize("not a link")
  end

  test "fetch: private, loopback, link-local and shared addresses aren't public" do
    %w[127.0.0.1 10.1.2.3 172.16.0.1 192.168.1.10 169.254.169.254 100.64.0.1 0.0.0.0 224.0.0.1 ::1 fd00::1 fe80::1 ::ffff:192.168.1.1].each do |address|
      assert_not Ical::Fetch.public?(address), address
    end
    assert Ical::Fetch.public?("142.250.114.101")
    assert Ical::Fetch.public?("2607:f8b0:4023:100d::66")
  end

  test "fetch: a host on a private network is refused before connecting" do
    error = assert_raises(Ical::Error) { Ical::Fetch.get("http://127.0.0.1:3100/calendar.ics") }
    assert_match(/private network/, error.message)
    assert_no_match(/calendar\.ics/, error.message, "messages name the host only, never the address")
  end
end
