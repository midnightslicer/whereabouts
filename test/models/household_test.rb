require "test_helper"

class HouseholdTest < ActiveSupport::TestCase
  test "a new household gets a readable, unique wall slug from its name" do
    first = Household.create!(name: "Grandma's House!")
    assert_equal "grandma-s-house", first.slug
    assert_equal "grandma-s-house-2", Household.create!(name: "Grandma's house").slug
    assert_equal "home", Household.create!(name: "!!!").slug
  end

  test "a slug can be edited but must be a plain address and unique" do
    household = households(:smiths)
    assert household.update(slug: "Our Place")
    assert_equal "our-place", household.slug

    other = Household.create!(name: "Others")
    assert_not other.update(slug: "our-place")
    assert_not other.update(slug: "")
  end

  test "member_statuses finds each member's current and next task in a fixed number of queries" do
    travel_to Time.zone.local(2026, 11, 24, 10, 0)
    household = households(:smiths)
    member = users(:member)
    Task.create!(household: household, title: "Later", assigned_to: member, starts_at: 2.hours.from_now)
    Task.create!(household: household, title: "Sooner", assigned_to: member, starts_at: 1.hour.from_now)
    Task.create!(household: household, title: "Now", assigned_to: member, status: :in_progress)
    Task.create!(household: household, title: "Done", assigned_to: member, status: :completed)

    queries = 0
    counter = ->(*, payload) { queries += 1 unless payload[:name] == "SCHEMA" }
    statuses = ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { household.member_statuses }

    assert_operator queries, :<=, 7 # tasks, locations, members with work hours and days off, last whereabouts: never one per member
    assert_equal "Now", statuses[member.id][:current].title
    assert_equal "Sooner", statuses[member.id][:next].title
    assert_equal({}, statuses[users(:admin).id])
  end

  test "member_statuses includes where each member last said they were" do
    household = households(:smiths)
    member = users(:member)
    yard = household.locations.create!(name: "Yard", kind: "yard")
    house = household.locations.create!(name: "House", kind: "house")
    LocationReport.create!(household: household, subject: member, location: yard, reported_by: member)
    LocationReport.create!(household: household, subject: member, location: house, reported_by: member, comment: "Inside")

    status = household.member_statuses[member.id]
    assert_equal "House", status[:location].location.name
    assert_equal "Inside", status[:location].comment
  end

  test "tasks can't end before they start" do
    task = Task.new(household: households(:smiths), title: "Oops", starts_at: Time.current, ends_at: 1.hour.ago)
    assert_not task.valid?
    assert task.errors.include?(:ends_at)
  end

  test "a shared event is on every card it's for, and the batched loaders agree" do
    smiths = households(:smiths)
    admin, member = users(:admin), users(:member)
    yard = smiths.locations.create!(name: "Yard", kind: "yard")
    travel_to Time.zone.local(2026, 11, 24, 10, 0) do
      picnic = Task.create!(household: smiths, title: "Picnic", assigned_to: admin, place: "Yard",
                            starts_at: 10.minutes.ago, ends_at: 1.hour.from_now)
      picnic.assignments.create!(user: member, status: "accepted")
      Task.create!(household: smiths, title: "Lunch", assigned_to: member, starts_at: 2.hours.from_now)

      [ smiths.member_statuses, smiths.member_statuses(members: smiths.board_members, places: smiths.places) ].each do |statuses|
        assert_equal [ "Picnic", "Picnic" ], [ statuses[admin.id][:current].title, statuses[member.id][:current].title ]
        assert_equal [ yard, yard ], [ statuses[admin.id][:at], statuses[member.id][:at] ]
        assert_equal "Lunch", statuses[member.id][:next].title
        assert_nil statuses[admin.id][:next]
      end
    end
  end

  test "next is only what's still to come today, so a weekly event isn't on the card all week" do
    smiths = households(:smiths)
    member = users(:member)
    travel_to Time.zone.local(2026, 11, 22, 12, 0) do # Sunday noon, church just over
      Task.create!(household: smiths, title: "Church", assigned_to: member, recurrence_interval: "weekly",
                   starts_at: Time.zone.local(2026, 11, 29, 10, 0), ends_at: Time.zone.local(2026, 11, 29, 11, 0))
      assert_nil smiths.member_statuses[member.id][:next]

      Task.create!(household: smiths, title: "Piano", assigned_to: member, starts_at: Time.zone.local(2026, 11, 22, 16, 0))
      assert_equal "Piano", smiths.member_statuses[member.id][:next].title
    end
  end

  test "an event at a typed place puts them somewhere else until they say otherwise" do
    smiths = households(:smiths)
    member = users(:member)
    house = smiths.locations.create!(name: "House", kind: "house")
    travel_to Time.zone.local(2026, 11, 24, 16, 0) do
      LocationReport.create!(household: smiths, subject: member, location: house, reported_by: member, created_at: 1.hour.ago)
      piano = Task.create!(household: smiths, title: "Piano", assigned_to: member, place: "Mrs. Lee's",
                           starts_at: 10.minutes.ago, ends_at: 50.minutes.from_now)
      status = smiths.member_statuses[member.id]
      assert status[:away]
      sections = Whereabouts.new(smiths.places, members: smiths.board_members, statuses: smiths.member_statuses,
                                 pets: [], pet_statuses: {}).sections
      assert_includes sections.find { |section| section.location.nil? }.people, member

      piano.update!(private: true)
      assert_nil smiths.member_statuses[member.id][:away]

      piano.update!(private: false)
      LocationReport.create!(household: smiths, subject: member, location: house, reported_by: member)
      assert_nil smiths.member_statuses[member.id][:away]
    end
  end

  test "a card's Next is later today on the household's clock, even when a job renders it on UTC" do
    smiths = households(:smiths)
    smiths.update!(time_zone: "Central Time (US & Canada)")
    member = users(:member)
    central = ActiveSupport::TimeZone["Central Time (US & Canada)"]
    Task.create!(household: smiths, title: "Tomorrow's shift", assigned_to: member,
                 starts_at: central.local(2026, 12, 12, 7), ends_at: central.local(2026, 12, 12, 15))
    Task.create!(household: smiths, title: "Late supper", assigned_to: member,
                 starts_at: central.local(2026, 12, 11, 21), ends_at: central.local(2026, 12, 11, 22))

    evening = central.local(2026, 12, 11, 19, 30) # 01:30 tomorrow in UTC
    Time.use_zone("UTC") do
      assert_equal "Late supper", smiths.member_statuses(evening)[member.id][:next].title
      assert_nil smiths.member_statuses(central.local(2026, 12, 11, 22, 30))[member.id][:next], "tomorrow's shift isn't later today"
    end
  end
end
