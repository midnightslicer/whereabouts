# Every minute (config/recurring.yml): moves finished recurring events on,
# and refreshes the boards of households where an event just started or
# ended, so cards flip to "In a meeting" and back without anyone touching
# anything. A synced calendar event at a place that isn't a location puts
# its person off property, the place as the note, until it's over
# (LocationReport.report_calendar_outings!).
class ScheduleTickJob < ApplicationJob
  queue_as :default

  def perform(now = Time.current, window = 70.seconds)
    Household.where(id: Task.ended_repeats(now).select(:household_id)).find_each { |household| household.roll_recurring_events!(now) }
    LocationReport.report_calendar_outings!(now)

    edges = Task.open.timed.where(starts_at: (now - window)..now)
                .or(Task.open.timed.where(ends_at: (now - window)..now))
    Household.where(id: edges.select(:household_id)).find_each(&:broadcast_refresh)
  end
end
