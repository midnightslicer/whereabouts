require "test_helper"

# Whereabouts Wrapped: when it arrives, the popup and banner, whose you may
# see, and that private things stay out of it.
class WrappedTest < ActionDispatch::IntegrationTest
  setup do
    @smiths = households(:smiths)
    @smiths.update!(time_zone: "Central Time (US & Canada)")
    @admin, @member = users(:admin), users(:member)
    HouseholdMembership.update_all(created_at: Time.utc(2026, 11, 1))
    User.update_all(last_seen_version: AppVersion::CURRENT)
    @barn = @smiths.all_locations.create!(name: "Barn")
    @rex = @smiths.all_pets.create!(name: "Rex")
    travel_to zone.local(2026, 12, 10, 12)
    3.times { @smiths.feedings.create!(pet: @rex, fed_by: @member) }
    @smiths.location_reports.create!(subject: @rex, location: @barn, reported_by: @member)
    @smiths.location_reports.create!(subject: @member, location: @barn, reported_by: @member)
    todo("Sweep the barn", @member)
    travel_to zone.local(2027, 1, 1, 9)
    sign_in @member.reload
  end

  test "it arrives January 1 on the household's clock" do
    assert_equal 2025, Wrapped.latest_year(@smiths, zone.local(2026, 12, 31, 23, 59))
    assert_equal 2026, Wrapped.latest_year(@smiths, zone.local(2027, 1, 1))

    travel_to zone.local(2026, 12, 31, 23, 59)
    get root_path
    assert_select "#wrapped_popup, #wrapped_banner", 0
    get wrapped_path(2026)
    assert_response :not_found
  end

  test "someone who joined afterward has none for that year" do
    @member.household_memberships.update_all(created_at: zone.local(2027, 1, 1, 1))
    get root_path
    assert_select "#wrapped_banner", 0
    get wrapped_path(2026)
    assert_response :not_found
  end

  test "a frozen year keeps the look it arrived in" do
    # The teaser, on the home page, in the year's own stylesheet, after the
    # app's, so a changed current design can't reach it.
    get root_path
    assert_select "#wrapped_popup"
    # "dynamic": a "reload" asset only this page has makes Turbo reload in full.
    assert_select "link[href*='wrapped-2026'][data-turbo-track=dynamic]"
    assert_select "link[href*='.css']", count: 4 # hearth, application, hearth_auth, wrapped-2026
    assert response.body.index("wrapped-2026") > response.body.index("hearth_auth")

    # And the pages themselves.
    get wrapped_path(2026)
    assert_select "link[href*='wrapped-2026']"
    assert_select "link[href*='.css']", count: 3 # hearth, application, wrapped-2026
    assert response.body.index("wrapped-2026") > response.body.index("/assets/application")
    assert_select ".wr-page"
  end

  test "a year that isn't frozen uses the current set" do
    year = Wrapped::VISUALS.keys.max + 1
    travel_to zone.local(year + 1, 1, 1, 9)
    sign_in @member.reload
    get root_path
    assert_select "#wrapped_popup"
    assert_select "link[rel=stylesheet][href*='/wrapped-']", 0 # application.css has the teaser

    get wrapped_path(year)
    assert_select ".wr-page"
    assert_select "link[rel=stylesheet][href*='/wrapped-']", 1
    assert_select "link[href=?]", ApplicationController.helpers.stylesheet_path("wrapped")
    post viewed_wrapped_path(year)
    assert_select ".wr-boxes"
  end

  test "a popup until it's closed, then a banner until it's dismissed, and always on the account page" do
    get root_path
    assert_select "dialog#wrapped_popup"
    post closed_wrapped_path(2026)
    assert_response :no_content

    get root_path
    assert_select "#wrapped_popup", 0
    assert_select "#wrapped_banner a[href=?]", wrapped_path(2026)
    post hidden_wrapped_path(2026)
    assert_redirected_to root_path
    follow_redirect!
    assert_select "#flash", text: /on your account page/
    assert_select "#wrapped_banner", 0

    get account_root_path
    assert_select "#wrapped a[href=?]", wrapped_path(2026)
  end

  test "watching it to the end puts the banner away, even after closing the popup" do
    post closed_wrapped_path(2026)
    post viewed_wrapped_path(2026)
    assert_response :success
    first = WrappedView.find_by(user: @member).viewed_at
    travel 1.hour
    post viewed_wrapped_path(2026)
    assert_equal first, WrappedView.find_by(user: @member).viewed_at
    get root_path
    assert_select "#wrapped_popup, #wrapped_banner", 0
  end

  test "someone else's opens only once you've both watched your own" do
    get person_wrapped_path(2026, @admin)
    assert_response :not_found

    WrappedView.mark!(@admin, @smiths, 2026, :viewed)
    get person_wrapped_path(2026, @admin)
    assert_response :not_found, "not before watching your own"
    get wrapped_path(2026)
    assert_select ".wr-boxes a", 0

    post viewed_wrapped_path(2026)
    assert_select ".wr-keep a[href=?]", account_root_path(anchor: "wrapped")
    assert_select ".wr-boxes a[href=?]", person_wrapped_path(2026, @admin)
    get person_wrapped_path(2026, @admin)
    assert_response :success

    WrappedView.where(user: @admin).delete_all
    get person_wrapped_path(2026, @admin)
    assert_response :not_found, "not before they've watched theirs"
    post viewed_wrapped_path(2026)
    assert_select ".wr-boxes li:not(.is-ready)", text: /Not opened yet/
  end

  test "another household's people and years are never shown" do
    other = User.create!(email: "other@example.test", password: "password123456", display_name: "Other")
    WrappedView.mark!(@member, @smiths, 2026, :viewed)
    get person_wrapped_path(2026, other)
    assert_response :not_found
    get wrapped_path(2031)
    assert_response :not_found
    sign_out @member
    get wrapped_path(2026)
    assert_response :redirect
  end

  test "every page renders for someone busy and for someone who did nothing" do
    get wrapped_path(2026)
    assert_select ".wr-page", 9 # no status set, so no door sign
    assert_select ".wr-slip", text: /Sweep the barn/
    assert_select ".wr-pet-name", text: "Rex?"
    assert_select ".wr-last", text: /Your most-spotted pet: once/
    assert_select ".wr-family-pet", text: /Rex, once/
    # The family's pages first, then their own, each saying which it is.
    assert_equal %w[cover stamps cans postcard receipt poster ribbon awards mailboxes], css_select(".wr-page").map { |page| page["data-page"] }
    assert_select ".wr-badge.is-family", 3
    assert_select ".wr-honors li .wr-medal svg", css_select(".wr-boxes li").size
    assert_select ".wr-badge:not(.is-family)", text: /Just you/, count: 4
    assert_select ".wr-receipt .wr-family", text: /1 to-do done, 100% by you/
    sign_in @admin
    get wrapped_path(2026)
    assert_response :success
    assert_select ".wr-receipt .wr-title", text: "No charge this year"
    assert_select ".wr-role", text: "Rookie of the Year"
    assert_select ".wr-role-line", text: /, for just getting started/
  end

  test "private items aren't shown or counted" do
    travel_to zone.local(2026, 12, 11, 12)
    todo("Buy the surprise", @member, private: true)
    dentist = @smiths.tasks.create!(title: "Secret", private: true, place: "Clinic", starts_at: Time.current, ends_at: 1.hour.from_now)
    dentist.assignments.create!(user: @member, status: "accepted")
    travel_to zone.local(2027, 1, 1, 9)

    wrapped = Wrapped.new(@smiths, 2026)
    assert_equal 1, wrapped.household_todos
    assert_equal 0, wrapped.household_events
    assert_equal [ "Barn" ], wrapped.story(@member).places.map(&:name)
    get wrapped_path(2026)
    assert_no_match(/surprise|Secret|Clinic/, response.body)
  end

  test "a calendar event counts as a status and as planning, synced or not" do
    travel_to zone.local(2026, 12, 11, 12)
    feed = CalendarFeed.new(household: @smiths, user: @member, url: "https://example.com/a.ics", availability: "busy")
    feed.save!(validate: false)
    series = CalendarSeries.create!(calendar_feed: feed, uid: "church")
    [ series, nil ].each_with_index do |from, hour|
      event = @smiths.tasks.create!(title: "Church", availability: "busy", starts_at: hour.hours.from_now, ends_at: (hour + 1).hours.from_now,
                                    calendar_series: from, calendar_key: (0 if from))
      event.assignments.create!(user: @member, status: "accepted")
    end
    StatusUpdate.create!(user: @member, availability: "busy")
    travel_to zone.local(2027, 1, 1, 9)

    wrapped = Wrapped.new(@smiths, 2026)
    assert_equal({ "busy" => 3 }, wrapped.story(@member).statuses)
    assert_equal 3, wrapped.count(:quiet, @member)
    assert_equal 2, wrapped.count(:events, @member)
    get wrapped_path(2026)
    assert_select ".wr-sign-card", text: /Do not disturb\s+3 times/
  end

  test "each day's work hours count as a status, by the schedule they had then, days off aside" do
    weekdays = ->(days) { days.map { |day| { weekday: day, from_time: "09:00", until_time: "17:00", place: "Office" } } }
    # Mondays and Tuesdays from Dec 14; only Mondays, text only, from Dec 28.
    WorkScheduleVersion.create!(user: @member, effective_at: zone.local(2026, 12, 14, 8), availability: "busy", shifts: weekdays.([ 1, 2 ]))
    WorkScheduleVersion.create!(user: @member, effective_at: zone.local(2026, 12, 28, 8), availability: "text", shifts: weekdays.([ 1 ]))
    @member.days_off.create!(starts_on: "2026-12-22", ends_on: "2026-12-22")

    story = Wrapped.new(@smiths, 2026).story(@member)
    assert_equal({ "busy" => 3, "text" => 1 }, story.statuses) # 14, 15, 21; 28
    assert_equal 4, story.places.find { |place| place.name == "Office" }.days
    early = Wrapped.new(@smiths, 2026, now: zone.local(2026, 12, 14, 8, 30)).story(@member)
    assert_empty early.statuses, "not before the day's work starts"
  end

  test "places count the days the board had them there, within the year" do
    place = Wrapped.new(@smiths, 2026).story(@member).places.first
    assert_equal 22, place.days # Dec 10 to 31
    assert_equal 31 + 28, Wrapped.new(@smiths, 2027, now: zone.local(2027, 2, 28, 12)).story(@member).places.first.days
  end

  test "only things from that year count" do
    @smiths.feedings.create!(pet: @rex, fed_by: @member)
    assert_equal 3, Wrapped.new(@smiths, 2026).count(:meals, @member)
  end

  test "Agent Augmented goes to whoever used an agent for the most items" do
    2.times { @smiths.agent_actions.create!(user: @admin, agent_name: "Hermes", action: "Fed", subject_type: "Feeding", subject_id: 1, created_at: zone.local(2026, 12, 10)) }
    3.times { @smiths.agent_actions.create!(user: @member, agent_name: "Hermes", action: "Fed", subject_type: "Feeding", subject_id: 1, created_at: zone.local(2026, 12, 10)) }
    wrapped = Wrapped.new(@smiths, 2026)
    assert_equal 3, wrapped.count(:agent_augmented, @member)
    assert_equal :agent_augmented, wrapped.roles[@member.id]
    assert_equal "Agent Augmented", wrapped.story(@member).role.title
  end

  test "titles go to whoever leads or comes close, one each" do
    wrapped = Wrapped.new(@smiths, 2026)
    assert_equal wrapped.roles.values.uniq, wrapped.roles.values
    assert_nil wrapped.roles[@admin.id]
    assert_equal [ 1, 2 ], [ @member, @admin ].map { |user| wrapped.rank(:meals, user) }
  end

  private

  def zone = ActiveSupport::TimeZone["Central Time (US & Canada)"]

  def todo(title, user, **options)
    @smiths.tasks.create!(title: title, status: :completed, finished_at: Time.current, finished_by: user, created_by: user, **options)
  end
end
