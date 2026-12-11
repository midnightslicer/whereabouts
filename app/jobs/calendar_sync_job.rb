# Every 15 minutes (config/recurring.yml): each synced calendar is fetched
# again and its changes copied onto its owner's schedule (CalendarSync).
# One that fails keeps what it had and says why on the Calendars page; a
# feed whose owner has left that household is skipped.
class CalendarSyncJob < ApplicationJob
  queue_as :default

  def perform(now = Time.current)
    CalendarFeed.where.not(url: nil).includes(:household, :user).find_each do |feed|
      next unless HouseholdMembership.exists?(household_id: feed.household_id, user_id: feed.user_id)

      feed.sync!(now: now)
    rescue StandardError => error
      Rails.logger.warn("Calendar sync failed for feed #{feed.id}: #{error.class}: #{error.message}")
    end
  end
end
