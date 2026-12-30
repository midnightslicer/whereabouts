# Whereabouts Wrapped: a household's year, added up. Each year's arrives on
# January 1 of the next, on the household's clock, for everyone who had
# joined by then. Nothing is stored but who has watched it (WrappedView):
# the numbers come from the history the app keeps anyway.
#
# Private items are never counted, not even in totals. "Places" are days the
# board had someone somewhere (a report holds until the next one), plus
# events and work hours at a place; days, not hours, because nobody reports
# every move.
#
#   wrapped = Wrapped.new(household, 2026)
#   wrapped.board(:meals)        # => [[user, 349], [user, 46], ...]
#   wrapped.story(user).pages    # => [:cover, :stamps, ...]
class Wrapped
  METRICS = %i[meals sightings todos places checkins events quiet agent_augmented].freeze

  # A year keeps the look it arrived in: the templates it renders from
  # (views/wrapped/<dir>) and the stylesheet with its colors and pages
  # (<stylesheet>.css, holding its own copy of the --wr-* tokens). Never
  # edit a frozen set; a year not here uses the current set (views/wrapped,
  # wrapped.css, the --wr-* tokens in application.css), and gets an entry
  # here when its turn comes to freeze.
  VISUALS = {
    2026 => { dir: "2026", stylesheet: "wrapped-2026" }
  }.freeze

  def self.visuals(year) = VISUALS[year]

  # A work place that isn't somewhere to send a postcard from.
  NOWHERE = /\A(remote|wfh|work(ing)? from home|home|online|virtual|zoom|teams|phone)\b/i

  Place = Data.define(:name, :location, :days)

  class << self
    # The newest year that's out. In development the year still going counts
    # too (config.x.wrapped_preview), so it can be seen before January.
    def latest_year(household, now = Time.current)
      year = now.in_time_zone(household.zone || Time.zone).year
      Rails.configuration.x.wrapped_preview == true ? year : year - 1 # unset, x.anything is truthy
    end

    # The years this person has a Wrapped for, newest first.
    def years_for(user, household, now = Time.current)
      joined = user.household_memberships.where(household: household).pick(:created_at) or return []
      first = joined.in_time_zone(household.zone || Time.zone).year
      first.upto(latest_year(household, now)).to_a.reverse
    end

    # What the home page should show: [year, :popup or :banner], or nil.
    def invitation_for(user, household, now = Time.current)
      year = years_for(user, household, now).first or return
      kind = WrappedView.invitation(WrappedView.find_by(user: user, household: household, year: year))
      [ year, kind ] if kind
    end
  end

  attr_reader :household, :year, :range, :zone

  def initialize(household, year, now: Time.current)
    @household, @year = household, year
    @zone = household.zone || Time.zone
    start = @zone.local(year)
    @range = start...[ @zone.local(year + 1), now ].min
  end

  def members
    @members ||= household.users.with_attached_avatar.order(:display_name).to_a
  end

  def story(user) = Story.new(self, members.find { |member| member == user })

  # Everyone and their count, most first.
  def board(metric)
    (@boards ||= {})[metric] ||= members.map { |member| [ member, count(metric, member) ] }.sort_by.with_index { |(_, n), i| [ -n, i ] }
  end

  def count(metric, member) = counts.fetch(metric).fetch(member.id, 0)
  def total(metric) = counts.fetch(metric).values.sum

  # 1 for the most; people level with each other share a place.
  def rank(metric, member)
    1 + board(metric).count { |_, n| n > count(metric, member) }
  end

  def pets
    @pets ||= household.all_pets.with_attached_photo.index_by(&:id)
  end

  def household_todos = @household_todos ||= todos.count
  def household_meals = @household_meals ||= feedings.size
  def household_sightings = @household_sightings ||= sightings.size
  def household_events = @household_events ||= events.size

  # [date, how many things happened], or nil in an empty year.
  def busiest_day
    @busiest_day ||= activity_dates.tally.max_by { |date, n| [ n, date ] }
  end

  # The first day anything was recorded, when the year started late.
  def first_day
    @first_day ||= activity_dates.min || range.begin.to_date
  end

  def last_day = (range.end - 1.second).to_date
  def full_year? = first_day <= Date.new(year, 1, 15)

  # Rows of [person, pet, time]; [person, pet, location].
  def feedings
    @feedings ||= household.feedings.where(created_at: range).pluck(:fed_by_id, :pet_id, :created_at)
  end

  def sightings
    @sightings ||= household.location_reports.where(subject_type: "Pet", created_at: range)
                            .pluck(:reported_by_id, :subject_id, :location_id, :created_at)
  end

  # { [user_id, "busy"] => times }: set by hand, by an event on their
  # schedule, synced ones included (keeping a calendar right is work too),
  # or by a day's work hours.
  def statuses
    @statuses ||= begin
      by_hand = StatusUpdate.where(user_id: members.map(&:id), created_at: range).group(:user_id, :availability).count
      by_event = events.flat_map { |event| event.fourth.map { |id| [ id, event.fifth ] } }.tally
      by_work = shifts_worked.map { |id, _, _, status| [ id, status ] }.tally
      [ by_event, by_work ].reduce(by_hand) { |all, more| all.merge(more) { |_, a, b| a + b } }
    end
  end

  # [person, title, finished at] for each to-do checked off.
  def todos
    @todos ||= household.tasks.completed.untimed.where(private: false, finished_at: range)
                        .pluck(:finished_by_id, :title, :finished_at)
  end

  # { user_id => [Place, ...] }, most days first.
  def places
    @places ||= place_days.transform_values do |days|
      days.map { |key, dates| Place.new(name: place_name(key), location: locations[key], days: dates.size) }
          .sort_by { |place| [ -place.days, place.name ] }
    end
  end

  def location_name(id) = locations[id]&.name

  # Each person's title for the year. Whoever has the biggest share of
  # something takes that one, then it's gone, so no two are the same. Only
  # for leading it or coming close; anyone else gets one from their
  # favorite pet (Story#role).
  CLOSE = 0.4
  ROLES = %i[todos meals sightings events checkins places quiet].freeze

  def roles
    @roles ||= begin
      given = {}
      # Agent Augmented belongs to whoever used an agent for the most items,
      # even if they also lead another contest, so it claims first.
      leader, most = board(:agent_augmented).first
      given[leader.id] = :agent_augmented if most.to_i.positive?
      claims = ROLES.flat_map do |metric|
        sum = total(metric)
        next [] if sum.zero?

        most = board(metric).first.last
        members.filter_map { |member| [ count(metric, member).fdiv(sum), metric, member ] if count(metric, member) >= [ most * CLOSE, 1 ].max }
      end
      claims.sort_by { |share, metric, member| [ -share, ROLES.index(metric), member.id ] }
            .each do |(_, metric, member)|
        given[member.id] = metric unless given.key?(member.id) || given.value?(metric)
      end
      given
    end
  end

  private

  def counts
    @counts ||= {
      meals: feedings.map(&:first).tally,
      sightings: sightings.map(&:first).tally,
      todos: todos.map(&:first).tally,
      places: places.transform_values(&:size),
      checkins: checkins.map(&:first).tally,
      events: events.flat_map(&:fourth).tally,
      quiet: statuses.each_with_object(Hash.new(0)) { |((id, kind), n), sum| sum[id] += n if kind == "busy" },
      # Items changed through an agent (AgentAction), by the key's person.
      agent_augmented: household.agent_actions.where(created_at: range).pluck(:user_id).tally
    }.transform_values { |tally| tally.except(nil) }
  end

  # "I'm at" reports: [person, location or nil for off property, time].
  def checkins
    @checkins ||= household.location_reports.where(subject_type: "User", created_at: range).order(:id)
                           .pluck(:subject_id, :location_id, :created_at)
  end

  # Events that weren't skipped: [starts at, location, typed place, [people], status].
  def events
    @events ||= household.tasks.timed.where(private: false, starts_at: range).where.not(status: :undone)
                         .includes(:assignments)
                         .map { |task| [ task.starts_at, task.location_id, task.place, task.assignments.select(&:accepted?).map(&:user_id), task.availability ] }
  end

  def activity_dates
    @activity_dates ||= [ *feedings.map(&:last), *sightings.map(&:last), *todos.map(&:last), *checkins.map(&:last), *events.map(&:first) ]
                        .map { |time| time.in_time_zone(zone).to_date }
  end

  def locations
    @locations ||= household.all_locations.with_attached_photo.index_by(&:id)
  end

  # { user_id => { location id or typed name => Set[dates] } }
  def place_days
    days = Hash.new { |people, id| people[id] = Hash.new { |all, key| all[key] = Set.new } }
    add_reported_days(days)
    events.each do |starts_at, location_id, place, people|
      key = location_id || typed_place(place) or next
      people.each { |id| days[id][key] << starts_at.in_time_zone(zone).to_date }
    end
    add_work_days(days)
    days.slice(*members.map(&:id))
  end

  # Where the board had each person, day by day: a report holds until the next.
  def add_reported_days(days)
    before = household.location_reports.where(subject_type: "User", created_at: ...range.begin).group(:subject_id).maximum(:id)
    carried = LocationReport.where(id: before.values).pluck(:subject_id, :location_id).map { |id, location| [ id, location, range.begin ] }
    (carried + checkins).group_by(&:first).each do |id, reports|
      reports.each_with_index do |(_, location_id, from), index|
        next unless location_id

        until_time = reports[index + 1]&.last || range.end - 1.second # midnight on January 1 is next year's
        days[id][location_id].merge(from.in_time_zone(zone).to_date..until_time.in_time_zone(zone).to_date)
      end
    end
  end

  # Work hours at a place.
  def add_work_days(days)
    shifts_worked.each do |id, date, place, _|
      key = typed_place(place)
      days[id][key] << date if key
    end
  end

  # Each day's work hours that have begun, days off aside, by the schedule
  # they had on that day: [person, date, place, status].
  def shifts_worked
    @shifts_worked ||= begin
      versions = WorkScheduleVersion.where(user_id: members.map(&:id), effective_at: ...range.end).order(:effective_at, :id).group_by(&:user_id)
      off = DayOff.where(user_id: versions.keys).group_by(&:user_id)
      versions.flat_map do |id, all|
        (all.first.effective_at.in_time_zone(zone).to_date.clamp(range.begin.to_date, nil)..last_day).filter_map do |date|
          next if off[id]&.any? { |day| day.covers?(date) }

          version = all.reverse_each.find { |candidate| candidate.effective_at.in_time_zone(zone).to_date <= date }
          shift = version.shifts.find { |candidate| candidate["weekday"] == date.wday }
          next unless shift && zone.parse("#{date.iso8601} #{shift['from_time']}") < range.end

          [ id, date, shift["place"], version.availability ]
        end
      end
    end
  end

  # A typed place's key: the location it names, else its first part without
  # the street address ("Joe's Diner, 12 Main St" is "Joe's Diner").
  def typed_place(place)
    name = place.to_s.split(",").first.to_s.squish
    return if name.blank? || name.match?(NOWHERE)

    location = locations.values.find { |candidate| candidate.name.casecmp?(name) }
    return location.id if location

    (@typed_names ||= {})[name.downcase] ||= name
    name.downcase
  end

  def place_name(key) = locations[key]&.name || @typed_names[key]
end
