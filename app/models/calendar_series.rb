# One event of a synced calendar and every date of it: all the dates that
# share its UID, which is how a calendar says "this repeats" (and how a
# date moved on its own stays part of it). Choices made here hold for
# every date, the ones already copied and the ones still to come:
#
#   availability  how reachable you are during it (nil: the feed's, or Free
#                 to call if the calendar shows it as free)
#   location      where it puts you (nil: the calendar's place, which
#                 counts if it names one of the household's locations)
#   place         or a place typed instead ("Other…"), which counts the
#                 same way
#   hidden        not on the schedule at all
#
# The calendar_* columns are what the calendar itself last said, so a
# change here can be applied to the copies without fetching it again.
class CalendarSeries < ApplicationRecord
  belongs_to :calendar_feed
  belongs_to :location, optional: true
  # Past dates stay as history when a series goes (the key is nullified).
  has_many :tasks, foreign_key: :calendar_series_id, inverse_of: :calendar_series

  enum :availability, { free: "free", text: "text", busy: "busy" }, prefix: :availability, validate: { allow_nil: true }

  normalizes :place, with: ->(place) { place.squish.presence }
  validates :place, length: { maximum: 60 }
  validate :location_in_household
  before_destroy :remove_upcoming_tasks

  # A calendar's LOCATION as a place on the schedule. Online meetings
  # (links) and dial-ins (phone numbers) aren't places, so they're nil; an
  # address on several lines becomes one.
  def self.place_from(text)
    return if text.blank? || text.match?(%r{://|\bwww\.}i)

    place = text.split(/\s*\n\s*/).compact_blank.join(", ").squish
    place unless place.empty? || place.match?(/\A[+\d\s().\-]{7,}\z/)
  end

  # The household location a calendar place names: the whole of it, or one
  # of its comma-separated parts ("Church, 123 Main St" is at "Church").
  def self.location_named_in(place, locations)
    return if place.blank?

    parts = [ place, *place.split(",") ].map(&:strip)
    locations.find { |location| parts.any? { |part| part.casecmp?(location.name) } }
  end

  def owned_by?(user)
    user.present? && calendar_feed.user_id == user.id
  end

  # How a date of it shows, given what the calendar says about that date.
  def choices(free:, private:, place:, locations:)
    spot = self.place || place # what they typed, else the calendar's
    at = location || self.class.location_named_in(spot, locations)
    { availability: availability || (free ? "free" : calendar_feed.availability),
      place: at&.name || spot&.truncate(60, separator: " ", omission: "…"),
      private: calendar_feed.private? || private }
  end

  # Where it shows you, in words: your choice, else the calendar's place
  # (as the household location it names, if it names one), else nil.
  def place_label(locations)
    spot = place || calendar_place
    location&.name || self.class.location_named_in(spot, locations)&.name || spot
  end

  # Its dates on the schedule from the start of today on.
  def upcoming_tasks(now = Time.current)
    tasks.where("COALESCE(tasks.ends_at, tasks.starts_at) > ?", now.beginning_of_day)
  end

  # Applies the choices above to its copied dates (past ones are history
  # and stay as they were). Hidden: they come off the schedule.
  def refresh_tasks!(locations: calendar_feed.household.locations.reload.to_a)
    if hidden?
      upcoming_tasks.destroy_all
    else
      attributes = choices(free: calendar_free?, private: calendar_private?, place: calendar_place, locations: locations)
      upcoming_tasks.includes(:assignments).find_each { |task| task.update!(attributes) }
    end
  end

  private

  def location_in_household
    errors.add(:location, "isn't one of this household's places") if location && location.household_id != calendar_feed&.household_id
  end

  def remove_upcoming_tasks
    upcoming_tasks.destroy_all
  end
end
