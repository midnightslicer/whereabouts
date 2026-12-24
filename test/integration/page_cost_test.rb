require "test_helper"

# How much each page asks of the database, and that it doesn't grow with the
# family, the pets or the history: every open board fetches itself again each
# minute and after every change.
class PageCostTest < ActionDispatch::IntegrationTest
  setup do
    @smiths = households(:smiths)
    @admin = users(:admin)
    @member = users(:member)
    @admin.update_columns(onboarding_dismissed_at: Time.current)
    sign_in @admin
    fill
    get root_path # settles the session
  end

  LIMITS = {
    "/" => 21, "/h/the-smiths" => 20, "/tasks" => 21, "/tasks?person=family" => 21,
    "/pets" => 15, "/pets/where" => 16, "/pets/feed" => 14, "/locations" => 20, "/account" => 20
  }.freeze

  test "the main pages stay within a few queries" do
    LIMITS.each do |path, limit|
      count = count_queries { get path }
      assert_response :success, path
      assert_operator count, :<=, limit, path
    end
  end

  test "they cost the same however many people, pets, places and items there are" do
    before = LIMITS.keys.index_with { |path| count_queries { get path } }
    3.times { fill }
    LIMITS.each_key { |path| assert_operator count_queries { get path }, :<=, before[path], path }
  end

  test "one person's change renders one card, in the same few queries for any family" do
    before = count_queries { Household.find(@smiths.id).broadcast_member_cards([ @member.id ]) }
    assert_operator before, :<=, 13
    3.times { fill }
    assert_equal before, count_queries { Household.find(@smiths.id).broadcast_member_cards([ @member.id ]) }
  end

  test "the lists that look up the newest or today's don't read the whole history" do
    plans = {
      "newest reports" => queries { LocationReport.latest_for(@smiths, "Pet", @smiths.pets.ids) },
      "newest meals" => queries { Feeding.latest_for(@smiths.pets.ids).to_a },
      "the day" => queries { PersonSchedule.current(@smiths, Time.current).to_a }
    }
    plans.each do |what, statements|
      statement = statements.find { |sql| sql.match?(/latest|UNION ALL/) }
      blanks = [ 1 ] * statement.count("?")
      plan = ActiveRecord::Base.connection.raw_connection.execute("EXPLAIN QUERY PLAN #{statement}", blanks).map { |row| row["detail"] || row.last }
      assert plan.any?, what
      assert_empty plan.grep(/SCAN (tasks|location_reports|feedings|latest)/), what
      assert_empty plan.grep(/SEARCH tasks USING .*\(household_id=\?\)/), what
    end
  end

  test "signed-in pages are private, and Link names only files everyone may have" do
    LIMITS.each_key do |path|
      get path
      assert_no_match(/public|s-maxage/, response.headers["Cache-Control"], path)
      links = response.headers["Link"].to_s.scan(/<([^>]+)>/).flatten
      assert links.any?, path
      links.each { |link| assert_match(%r{\A/assets/}, link) }
    end
  end

  private

  # Another member, pet and place, each with a photo, and things to do.
  def fill
    n = SecureRandom.hex(3)
    person = User.create!(email: "#{n}@example.test", password: "password123456", display_name: n)
    @smiths.household_memberships.create!(user: person)
    place = @smiths.locations.create!(name: "Place #{n}", kind: "house")
    pet = @smiths.pets.create!(name: "Pet #{n}", home: place)
    { person.avatar => person, place.photo => place, pet.photo => pet }.each_key do |photo|
      photo.attach(io: file_fixture("avatar.png").open, filename: "a.png", content_type: "image/png")
    end
    LocationReport.create!(household: @smiths, subject: pet, location: place, reported_by: person)
    LocationReport.create!(household: @smiths, subject: person, location: place, reported_by: person)
    Feeding.create!(household: @smiths, pet: pet, fed_by: person)
    [ person, @admin ].each do |whose|
      task = Task.create!(household: @smiths, title: "To do #{n}", created_by: person, assigned_to: whose)
      task.assignments.create!(user: @member, status: "pending")
      now = Time.current
      Task.create!(household: @smiths, title: "Event #{n}", created_by: whose, assigned_to: whose, place: place.name,
                   starts_at: now - 5.minutes, ends_at: now + 5.minutes)
    end
    Task.create!(household: @smiths, title: "Anyone #{n}", created_by: person)
  end

  def count_queries(&) = queries(&).size

  def queries(&)
    ActiveRecord::Base.connection.clear_query_cache # one test, one cache; each real request starts without
    seen = []
    counter = ->(event) { seen << event.payload[:sql] unless event.payload[:cached] || event.payload[:name].in?(%w[SCHEMA TRANSACTION]) }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &)
    seen
  end
end
