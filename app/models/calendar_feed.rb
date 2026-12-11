# Someone's calendar (the secret .ics address Google, Proton, Apple,
# Outlook or Nextcloud gives out), copied onto their schedule in one
# household, so they don't keep two calendars. CalendarSync does the
# copying: on adding it, from "Sync now", and every 15 minutes
# (CalendarSyncJob). Its events are grouped into CalendarSeries by UID,
# where choices for every date of one live.
#
# The address is a key to the whole calendar: it's encrypted, never shown
# back (only its host), and never logged.
class CalendarFeed < ApplicationRecord
  # How far ahead events are copied. The schedule shows two weeks; the rest
  # is there for clashes when someone adds something further out.
  HORIZON = 8.weeks
  MAX_PER_PERSON = 5

  belongs_to :household
  belongs_to :user
  has_many :series, class_name: "CalendarSeries", inverse_of: :calendar_feed, dependent: :destroy

  encrypts :url
  enum :availability, { free: "free", text: "text", busy: "busy" }, prefix: :availability

  normalizes :url, with: ->(url) { Ical::Fetch.normalize(url) || url.strip }
  normalizes :name, with: ->(name) { name.squish.presence }

  validates :url, presence: { message: "is needed: paste your calendar's address" }, if: -> { new_record? || will_save_change_to_url? }
  validate :url_is_a_link, if: :will_save_change_to_url?
  validates :name, length: { maximum: 60 }
  validates :availability, inclusion: { in: availabilities.keys }
  validate :within_limit, on: :create

  scope :for_person, ->(household, user) { where(household: household, user: user).order(:created_at) }

  # What to call it: its name, else the calendar's host.
  def label
    name || host || "Your calendar"
  end

  def host
    URI.parse(url.to_s).host
  rescue URI::InvalidURIError
    nil
  end

  # Copies its events now. False (with last_error set) if it couldn't.
  def sync!(now: Time.current)
    CalendarSync.new(self, now: now).run
  end

  # The events of it on the schedule from the start of today on.
  def upcoming_tasks(now = Time.current)
    household.tasks.where(calendar_series_id: series.select(:id)).where("COALESCE(tasks.ends_at, tasks.starts_at) > ?", now.beginning_of_day)
  end

  # After changing how its events show (availability, private): their
  # dates on the schedule follow at once, without fetching it again.
  def refresh_tasks!
    locations = household.locations.reload.to_a
    Household.batching_cards { series.includes(:location).find_each { |series| series.refresh_tasks!(locations: locations) } }
  end

  private

  def url_is_a_link
    errors.add(:url, "doesn't look like a calendar link (it starts with https:// or webcal://)") if url.present? && Ical::Fetch.normalize(url).nil?
  end

  def within_limit
    return if user.nil? || household.nil?
    return if CalendarFeed.where(user: user, household: household).count < MAX_PER_PERSON

    errors.add(:base, "You can sync up to #{MAX_PER_PERSON} calendars.")
  end
end
