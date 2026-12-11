# Copies a CalendarFeed's events onto its owner's schedule: every timed
# date from the start of today to CalendarFeed::HORIZON ahead becomes an
# event (a Task) for them, found again next time by its series (UID) and
# `calendar_key` (the date it was first planned for), so their status and
# the series' choices survive each sync. Dates the calendar no longer has
# come off; anything before today is history and stays.
#
# Not copied: all-day events (birthdays, holidays, "vacation" blocks would
# mark someone busy all day), cancelled dates, and hidden series. Copies
# don't notify anyone, don't send event reminders (their calendar app does
# that) and don't repeat on their own: each date is its own copy.
#
# A feed that can't be fetched or read keeps its copies as they were and
# says why in last_error.
class CalendarSync
  attr_reader :feed, :error, :count

  def initialize(feed, now: Time.current)
    @feed = feed
    @now = now
  end

  def run
    raise Ical::Error, "This calendar's address was lost when the app was restored on a new server. Paste it again." if feed.url.blank?

    zone = feed.household.zone || Time.zone
    calendar = Ical::Parser.parse(Ical::Fetch.get(feed.url), default_zone: zone)
    Time.use_zone(zone) { copy(calendar) }
    true
  rescue Ical::Error => error
    @error = error.message
    feed.update_columns(last_error: error.message, updated_at: Time.current) if feed.persisted?
    false
  end

  private

  def copy(calendar)
    from = @now.in_time_zone.beginning_of_day
    expander = Ical::Occurrences.new(calendar)
    dates = expander.between(from, @now + CalendarFeed::HORIZON).reject(&:all_day)
    locations = feed.household.locations.reload.to_a
    kept = []

    Household.batching_cards do
      CalendarFeed.transaction do
        series = feed.series.includes(:location).index_by(&:uid)
        dates.group_by(&:uid).each do |uid, its_dates|
          one = series[uid] ||= feed.series.new(uid: uid)
          remember(one, its_dates)
          next if one.hidden?

          copies = one.tasks.where(calendar_key: its_dates.map(&:key)).includes(:assignments).index_by(&:calendar_key)
          its_dates.each do |date|
            task = copies[date.key] || new_copy(one, date)
            task.assign_attributes(attributes_for(one, date, locations))
            task.save! if task.changed?
            kept << task.id
          end
        end
        feed.upcoming_tasks(from).where.not(id: kept).destroy_all

        unrepeatable = expander.unrepeatable.uniq.size
        feed.update!(name: feed.name || calendar.name&.truncate(60), last_synced_at: @now, last_error: nil,
                     warning: (unrepeatable.zero? ? nil : "#{unrepeatable} repeating #{'event'.pluralize(unrepeatable)} " \
                                                       "#{unrepeatable == 1 ? 'uses' : 'use'} a rule this can't follow, so only " \
                                                       "#{unrepeatable == 1 ? 'its' : 'their'} first date shows."))
      end
    end
    @count = kept.size
  end

  # What the calendar says about the event as a whole, for its page and
  # for applying a change to its dates later without fetching it again.
  def remember(series, dates)
    event = dates.find { |date| date.event.recurrence_id.nil? }&.event || dates.first.event
    series.assign_attributes(title: event.summary&.truncate(120) || series.title || "Busy",
                             calendar_place: CalendarSeries.place_from(event.location),
                             calendar_free: event.transparent?, calendar_private: event.private?,
                             repeats: series.repeats || dates.many? || dates.first.repeats)
    series.save! if series.changed?
  end

  def new_copy(series, date)
    series.tasks.new(household: feed.household, created_by: feed.user, calendar_key: date.key, assigned_to: feed.user)
  end

  def attributes_for(series, date, locations)
    event = date.event
    ends_at = date.ends_at > date.starts_at ? date.ends_at : date.starts_at + Task::DEFAULT_LENGTH
    { title: event.summary&.truncate(120) || series.title || "Busy", starts_at: date.starts_at, ends_at: ends_at }
      .merge(series.choices(free: event.transparent?, private: event.private?,
                            place: CalendarSeries.place_from(event.location), locations: locations))
  end
end
