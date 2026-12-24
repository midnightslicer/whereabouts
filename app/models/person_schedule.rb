# One person's schedule as the Schedule page shows it, loaded in one query:
#
#   now     what they're doing (an event in progress, else a started to-do)
#   todos   their running to-do list: open, untimed, due by today
#   today   today's events, past ones included (shown dimmed)
#   later   events after today and to-dos held for a later day
#   done    what they finished or skipped today
#   at      the location their current event puts them at, if any
#   work    today's work hours (a WorkBlock), unless they're off
#   off     today's DayOff, if they're off
#   days_off coming days off
#   waiting  items others added for them that clash, awaiting their OK
#   following items they added for others with "follow up" on (only when
#            looking at their own day)
class PersonSchedule
  UPCOMING_DAYS = 14
  # "Coming up" on someone's day: the next few days, not the whole fortnight
  # (a synced calendar would make it a wall). The rest is `later_count`.
  COMING_UP_DAYS = 3

  attr_reader :person, :now, :todos, :today, :later, :later_count, :done, :at, :work, :off, :days_off, :waiting, :following

  # Everyone's schedules for the family view at once: one query for all
  # their items rather than a few per person. `members` should have their
  # work_shifts and days_off loaded (Household#board_members). Only what
  # that view shows: no waiting or following lists.
  def self.for_family(household, members, viewer:, places: household.locations.to_a, now: Time.current)
    rows = Task.preload_from(places, window(household, now), [ :location, :assignments ])
    by_person = Hash.new { |hash, id| hash[id] = [] }
    rows.each { |task| task.assignments.each { |assignment| by_person[assignment.user_id] << task if assignment.accepted? } }
    members.index_with do |member|
      new(household, member, viewer: viewer, now: now, places: places, items: by_person.fetch(member.id, []), lists: false)
    end
  end

  # Items that could be on someone's day: open ones, or finished since
  # midnight, starting before the horizon.
  def self.window(household, now)
    current(household, now).where("tasks.starts_at IS NULL OR tasks.starts_at < :horizon", horizon: now + UPCOMING_DAYS.days)
  end

  # The household's open items and the ones finished since midnight. Two
  # index lookups joined by id, because SQLite answers the plain OR by
  # reading everything the household ever did, more every year.
  def self.current(household, now)
    open = household.tasks.open.select(:id)
    finished = household.tasks.where(finished_at: now.beginning_of_day..).select(:id)
    Task.where("tasks.id IN (#{open.to_sql} UNION ALL #{finished.to_sql})")
  end

  # On their schedule (accepted), looked up per item: `current` has already
  # narrowed them down to a few.
  ACCEPTED_BY = "EXISTS (SELECT 1 FROM task_assignments mine WHERE mine.task_id = tasks.id " \
                "AND mine.user_id = ? AND mine.status = 'accepted')".freeze

  # What a row on the schedule shows about its people.
  ROW_ASSOCIATIONS = [ :created_by, :location, { assignments: { user: { avatar_attachment: :blob } } } ].freeze

  # `viewer` sees others' private to-dos not at all, and their private
  # events only as "Busy" (the views ask Task#visible_to?). `items` and
  # `places` skip their queries when the caller has them; `lists: false`
  # skips the waiting and following lists. `members`, if the page has them
  # loaded, are who the rows' people are taken from.
  def initialize(household, person, viewer: person, now: Time.current, places: nil, items: nil, lists: true, members: [])
    @person = person
    today = now.to_date
    places ||= household.locations.to_a
    fresh = items.nil?
    items ||= self.class.window(household, now).where(ACCEPTED_BY, person.id).to_a
    waiting = lists ? household.tasks.open.for_person(person, "pending").order(:starts_at).to_a : []
    @following = lists && viewer == person ? following_for(household, person, now) : []
    Task.preload_from([ *places, *members ], (fresh ? items : []) + waiting + @following, ROW_ASSOCIATIONS)
    @waiting = waiting.select { |task| task.visible_to?(viewer) }
    items = items.reject { |task| !task.timed? && !task.visible_to?(viewer) }

    open, closed = items.partition(&:open?)
    @done = closed.sort_by { |task| task.finished_at || task.updated_at }.reverse
    @off = person.day_off_on(today)
    @days_off = person.days_off.select { |off| off.ends_on >= today && !off.covers?(today) }
    @work = WorkBlock.on(person, today, locations: places)
    midnight = now.beginning_of_day
    @today = (items.select { |task| task.timed? && task.starts_at.to_date <= today && task.finishes_at > midnight && !task.undone? } +
              [ @work ].compact).sort_by(&:starts_at)
    @now = open.find { |task| task.happening_at?(now) } || open.find(&:in_progress?) ||
           WorkBlock.current(person, now, locations: places)
    @at = @now&.whereabouts(now)
    @todos = open.reject(&:timed?).reject { |task| task.later?(today) }
                 .sort_by { |task| [ task.in_progress? ? 0 : 1, task.due_on || Date.new(9999), task.created_at ] }
    later = open.select { |task| task.timed? ? task.starts_at.to_date > today : task.later?(today) }
    @later, beyond = later.partition { |task| (task.timed? ? task.starts_at.to_date : task.due_on) <= today + COMING_UP_DAYS }
    @later = @later.sort_by { |task| task.timed? ? task.starts_at : task.due_on.in_time_zone }
    @later_count = beyond.size
  end

  private

  def following_for(household, person, now)
    self.class.current(household, now).where(created_by: person, follow_up: true)
        .where("NOT #{ACCEPTED_BY}", person.id).order(:created_at).to_a
  end
end
