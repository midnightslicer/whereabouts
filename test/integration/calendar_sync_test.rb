require "test_helper"

class CalendarSyncFlowTest < ActionDispatch::IntegrationTest
  CENTRAL = "Central Time (US & Canada)".freeze
  SECRET = "https://calendar.example.com/private-abc123/basic.ics".freeze

  setup do
    @smiths = households(:smiths)
    @smiths.update!(time_zone: CENTRAL)
    @member = users(:member)
    @admin = users(:admin)
    @church = @smiths.locations.create!(name: "First Church", kind: "other")
    @ics = file_fixture("calendar.ics").read
    @fetched = []
    Ical::Fetch.transport = ->(url) { @fetched << url; @ics }
    @now = Time.find_zone(CENTRAL).local(2026, 3, 1, 9)
  end

  teardown { Ical::Fetch.transport = nil }

  def add_calendar(availability: "text")
    post calendar_feeds_path, params: { calendar_feed: { url: SECRET.sub("https", "webcal"), availability: availability, private: "0" } }
  end

  test "add a calendar: it syncs at once, its events are on your day, and the address is never shown back" do
    travel_to @now do
      sign_in @member
      get tasks_path
      assert_select "a[href=?]", calendar_feeds_path, text: /Calendar sync/

      add_calendar
      assert_redirected_to calendar_feeds_path
      assert_equal [ SECRET ], @fetched, "webcal:// is fetched as https://"
      follow_redirect!
      assert_select ".flash-notice", text: /Synced Family: 20 events on your schedule/
      assert_select "h2", text: /Family/
      assert_select ".sched-title", text: /Church/
      assert_select ".task-meta", text: /calendar\.example\.com/
      assert_no_match(/private-abc123/, response.body)

      get tasks_path
      assert_select ".sched-title", text: "Church"
      assert_select ".sched-item", text: /Church.*Calendar/m
    end
  end

  test "a link that doesn't give a calendar isn't kept, and the form says why" do
    @ics = "<html>Sign in to Google</html>"
    travel_to @now do
      sign_in @member
      assert_no_difference -> { CalendarFeed.count } do
        add_calendar
      end
      assert_response :unprocessable_content
      assert_select ".form-errors, #error_explanation, .flash-alert, li", text: /isn't a calendar/
    end
  end

  test "a calendar whose first sync breaks unexpectedly isn't kept either" do
    Ical::Fetch.transport = ->(_url) { raise IOError, "boom" }
    travel_to @now do
      sign_in @member
      assert_no_difference -> { CalendarFeed.count } do
        assert_raises(IOError) { add_calendar }
      end
    end
  end

  test "change one date of a repeating event from your day: every date follows, and the next sync keeps it" do
    travel_to @now do
      sign_in @member
      add_calendar
      church = CalendarSeries.find_by!(uid: "church@test")
      first = church.tasks.order(:starts_at).first

      get tasks_path
      assert_select "a[href=?]", edit_calendar_series_path(church, from: "schedule")
      get edit_task_path(first)
      assert_redirected_to edit_calendar_series_path(church, from: "schedule")
      follow_redirect!
      assert_select "h1", text: "Church"
      assert_select ".task-recurrence", text: /Repeats/

      patch calendar_series_path(church), params: { from: "schedule", calendar_series: { availability: "busy", where: "", hidden: "0" } }
      assert_redirected_to tasks_path
      follow_redirect!
      assert_select ".flash-notice", text: /every date of Church shows you as Do not disturb/
      assert_equal %w[busy], church.tasks.distinct.pluck(:availability)

      post sync_calendar_feed_path(church.calendar_feed)
      assert_equal %w[busy], church.tasks.reload.distinct.pluck(:availability)
    end
  end

  test "while a synced event is on, you show at its place, with its status" do
    travel_to Time.find_zone(CENTRAL).local(2026, 3, 1, 10, 30) do
      sign_in @member
      add_calendar(availability: "busy")
      sign_in @admin
      get root_path
      assert_select "##{dom_id(@church, :board_place)} #{card(@member)} .person-now", text: /Church/
      assert_select "#{card(@member)} .avail-busy"
    end
  end

  test "Other… puts every date at a place you type, and a typed household location counts as being there" do
    travel_to @now do
      sign_in @member
      add_calendar
      club = CalendarSeries.find_by!(uid: "club@test")
      get edit_calendar_series_path(club)
      assert_select "select[name=?] option[value=?]", "calendar_series[where]", Task::OTHER_PLACE, text: "Other…"
      assert_select ".place-other input[name=?]", "calendar_series[place_other]"

      patch calendar_series_path(club), params: { calendar_series: { availability: "", where: Task::OTHER_PLACE, place_other: "Grandma's house", hidden: "0" } }
      follow_redirect!
      assert_select ".flash-notice", text: /at Grandma's house/
      assert_equal [ [ "Grandma's house", nil ] ], club.tasks.distinct.pluck(:place, :location_id)
      get edit_calendar_series_path(club)
      assert_select "option[value=?][selected]", Task::OTHER_PLACE
      assert_select "input[name=?][value=?]", "calendar_series[place_other]", "Grandma's house"

      patch calendar_series_path(club), params: { calendar_series: { where: Task::OTHER_PLACE, place_other: "first church" } }
      assert_equal [ @church.id ], club.tasks.distinct.pluck(:location_id)

      patch calendar_series_path(club), params: { calendar_series: { where: "" } }
      assert_nil club.reload.place
      assert_equal [ "Big house" ], club.tasks.distinct.pluck(:place), "back to the calendar's place"
    end
  end

  test "hide an event: it comes off your day; show it again and it comes back" do
    travel_to @now do
      sign_in @member
      add_calendar
      club = CalendarSeries.find_by!(uid: "club@test")
      patch calendar_series_path(club), params: { calendar_series: { availability: "", where: "", hidden: "1" } }
      assert_equal 0, club.upcoming_tasks.count
      get calendar_feeds_path
      assert_select ".sched-meta", text: /Not shown here/

      patch calendar_series_path(club), params: { calendar_series: { availability: "", where: "", hidden: "0" } }
      assert_equal 2, club.upcoming_tasks.count
    end
  end

  test "your calendars are yours: others get 404, and can't edit your events" do
    travel_to @now do
      sign_in @member
      add_calendar
      feed = CalendarFeed.last
      church = feed.series.find_by!(uid: "church@test")
      task = church.tasks.first

      sign_in @admin
      get calendar_feeds_path
      assert_select ".sched-title", text: /Church/, count: 0
      post sync_calendar_feed_path(feed)
      assert_response :not_found
      delete calendar_feed_path(feed)
      assert_response :not_found
      get edit_calendar_series_path(church)
      assert_response :not_found
      patch calendar_series_path(church), params: { calendar_series: { hidden: "1" } }
      assert_response :not_found
      assert_not church.reload.hidden?

      # An admin can edit anyone's items, but not a calendar's copy.
      get edit_task_path(task)
      assert_redirected_to tasks_path(person: @member.id)
      patch task_path(task), params: { task: { title: "Hacked" } }
      assert_equal "Church", task.reload.title

      get tasks_path(person: @member.id)
      assert_select "a[href^=?]", "/calendar_series/", count: 0
    end
  end

  test "private: everyone else sees only Busy" do
    travel_to @now do
      sign_in @member
      post calendar_feeds_path, params: { calendar_feed: { url: SECRET, availability: "text", private: "1" } }
      sign_in @admin
      get tasks_path(person: @member.id)
      assert_select ".sched-title", text: /Church|Book club|Stand-up/, count: 0
      assert_select ".sched-item.is-private .sched-title", text: "Busy"
    end
  end

  test "change a calendar's default, or remove it" do
    travel_to @now do
      sign_in @member
      add_calendar
      feed = CalendarFeed.last
      patch calendar_feed_path(feed), params: { calendar_feed: { availability: "busy", private: "0", url: "" } }
      assert_redirected_to calendar_feeds_path
      assert_equal "busy", feed.reload.availability
      assert_equal SECRET, feed.url, "a blank address keeps the one it has"
      assert_equal %w[busy], feed.series.find_by!(uid: "church@test").tasks.distinct.pluck(:availability)

      delete calendar_feed_path(feed)
      assert_redirected_to calendar_feeds_path
      assert_equal 0, Task.where(title: "Church").count
    end
  end
end
