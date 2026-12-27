class User < ApplicationRecord
  # Devise, passkeys, two-step verification and sign-in links. No
  # :registerable: accounts come only from setup and invitations.
  include HearthAuth::Authenticatable

  PALETTE = %w[
    #6366f1 #8b5cf6 #ec4899 #f43f5e #ef4444 #f97316 #f59e0b #eab308
    #84cc16 #22c55e #10b981 #14b8a6 #06b6d4 #0ea5e9 #3b82f6 #64748b
    #a8a29e #d97706 #9333ea #0f766e
  ].freeze

  include SmallPhoto

  small_photo :avatar

  validates :display_name, presence: true, length: { maximum: 60 }
  validates :color, format: { with: /\A#[0-9a-fA-F]{6}\z/, message: "must be a 6-digit hex color" }
  validate :birthday_not_in_future
  validates :work_availability, inclusion: { in: %w[free text busy] }

  # Notification settings (the Notifications page).
  REMINDER_LEADS = [ 5, 15, 30, 60 ].freeze
  DIGEST_HOURS = (0..23).freeze
  QUIET_STEP = 30 # quiet hours start and end on the hour or half hour
  validates :reminder_lead_minutes, inclusion: { in: REMINDER_LEADS }
  validates :digest_hour, inclusion: { in: DIGEST_HOURS }
  validates :quiet_hours_start, :quiet_hours_end,
            inclusion: { in: (0...24 * 60).step(QUIET_STEP).to_a, message: "isn't a time" }, allow_nil: true
  validate :quiet_hours_complete

  has_many :household_memberships, dependent: :destroy
  has_many :households, through: :household_memberships
  has_many :push_subscriptions, dependent: :delete_all
  has_many :notification_preferences, dependent: :delete_all
  has_many :reminders_sent, class_name: "ReminderSent", dependent: :delete_all
  has_many :task_assignments, dependent: :delete_all
  has_many :residences, dependent: :delete_all
  has_many :wrapped_views, dependent: :delete_all
  has_many :status_updates, dependent: :delete_all
  has_many :work_schedule_versions, dependent: :delete_all
  has_many :finished_tasks, class_name: "Task", foreign_key: :finished_by_id, dependent: :nullify
  has_many :created_tasks, class_name: "Task", foreign_key: :created_by_id, dependent: :nullify
  has_many :invitations_sent, class_name: "Invitation", foreign_key: :invited_by_id, dependent: :nullify
  has_many :location_reports, as: :subject, dependent: :delete_all
  has_many :location_reports_made, class_name: "LocationReport", foreign_key: :reported_by_id, dependent: :nullify
  has_many :feedings_given, class_name: "Feeding", foreign_key: :fed_by_id, dependent: :nullify
  has_many :pet_subscriptions, dependent: :delete_all
  has_many :work_shifts, -> { order(:weekday) }, dependent: :delete_all
  has_many :days_off, -> { order(:starts_on) }, class_name: "DayOff", dependent: :delete_all
  # Calendars synced onto their schedule (one household each).
  has_many :calendar_feeds, dependent: :destroy
  has_many :pets_added, class_name: "Pet", foreign_key: :created_by_id, dependent: :nullify
  has_many :locations_added, class_name: "Location", foreign_key: :created_by_id, dependent: :nullify

  # The colour picker's "Custom color" box. It has its own name so it can't
  # override the palette swatch (both used to post user[color], and the box,
  # prefilled with the old colour, came last and won). Filled in, it wins.
  attr_accessor :custom_color

  before_validation :apply_custom_color
  # New accounts aren't told what changed before they joined (AppVersion).
  before_create { self.last_seen_version ||= AppVersion::CURRENT }
  before_validation :normalize_color

  # A colour from the palette nobody in the household is using yet, so new
  # people get a distinct card without having to pick one.
  def self.suggested_color(household = nil)
    taken = household ? household.users.pluck(:color) : []
    (PALETTE - taken).sample || PALETTE.sample
  end

  # The person card for this user, re-rendered on every board they're on
  # (after a name, colour or photo change).
  def broadcast_card
    households.each { |household| household.broadcast_member_cards([ id ]) }
  end

  def works?
    work_shifts.any?
  end

  # Who may listen is only checked when a page connects, so signing someone
  # out everywhere, or taking them out of a household, also closes the live
  # connections they have. A page that's still allowed connects again itself.
  def close_live_connections
    ActionCable.server.remote_connections.where(current_user: self).disconnect
  rescue StandardError => error
    Rails.logger.warn("Closing live connections failed for user #{id}: #{error.class}: #{error.message}")
  end

  def sign_out_everywhere!
    super
    close_live_connections
  end

  # A new password ends every other session, so it does this too.
  after_update_commit :close_live_connections, if: :saved_change_to_encrypted_password?

  # ---- Notifications ----

  # This person's choice for a kind of update, saved or the default.
  def notification_preference(category)
    category = NotificationPreference.category(category).key
    notification_preferences.find { |preference| preference.category == category } ||
      NotificationPreference.new(user: self, category: category)
  end

  def notifications_paused?(now = Time.current)
    notifications_paused_until.present? && notifications_paused_until > now
  end

  def quiet_hours?
    quiet_hours_start.present? && quiet_hours_end.present? && quiet_hours_start != quiet_hours_end
  end

  # Whether `time` falls in quiet hours, read on `time`'s own clock (pass it
  # in the household's zone). 22:00-07:00 runs across midnight.
  def quiet_at?(time)
    return false unless quiet_hours?

    minute = time.hour * 60 + time.min
    if quiet_hours_start < quiet_hours_end
      minute >= quiet_hours_start && minute < quiet_hours_end
    else
      minute >= quiet_hours_start || minute < quiet_hours_end
    end
  end

  def day_off_on(date = Date.current)
    days_off.find { |off| off.covers?(date) }
  end

  # The house they live in, in this household.
  def home_in(household)
    household_memberships.find_by(household: household)&.home
  end

  # In memory when the households are already loaded, else one query.
  def member_of?(household)
    households.include?(household)
  end

  private

  def apply_custom_color
    self.color = custom_color if custom_color.present?
  end

  def quiet_hours_complete
    return if quiet_hours_start.nil? == quiet_hours_end.nil?

    errors.add(:base, "Quiet hours need both a start and an end.")
  end

  def birthday_not_in_future
    errors.add(:birthday, "can't be in the future") if birthday && birthday > Date.current
  end

  def normalize_color
    self.color = color.to_s.strip.downcase.presence || PALETTE.first
    self.color = "##{color}" unless color.start_with?("#")
  end
end
