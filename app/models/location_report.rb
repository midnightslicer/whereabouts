# "<pet or person> is at <location>", with an optional short comment. The
# newest report for a subject is where it is now, until someone reports it
# somewhere else. Pets can be reported by anyone in the household; people
# only report themselves (enforced by the controllers, which never take a
# person from params).
class LocationReport < ApplicationRecord
  SUBJECT_TYPES = %w[Pet User].freeze
  COMMENT_MAX = 140

  belongs_to :household
  belongs_to :subject, polymorphic: true
  belongs_to :location, optional: true
  belongs_to :reported_by, class_name: "User", optional: true
  # The calendar event that made this report (.report_calendar_outings!):
  # it only holds while that's on.
  belongs_to :task, optional: true

  validates :subject_type, inclusion: { in: SUBJECT_TYPES }
  # "Off property": a report with no location at all. People say it about
  # themselves (the "I'm at" chips); anyone can say it of a pet (the Where
  # board's Off property row).
  attr_accessor :off_property

  validates :location, presence: true, on: :create, unless: :off_property
  SPOTS = %w[inside outside].freeze

  validates :comment, length: { maximum: COMMENT_MAX }
  validates :spot, inclusion: { in: SPOTS }, allow_nil: true
  validate :everything_in_household, on: :create
  validate -> { Location.new_location_errors(location).each { |message| errors.add(:base, message) } }, on: :create

  normalizes :comment, with: ->(comment) { comment.squish.presence }
  normalizes :spot, with: ->(spot) { spot.strip.downcase.presence }
  # Inside/outside only means something at a house; penned up only means
  # something outside at a house (the house's pen), nowhere else.
  before_validation do
    self.spot = nil unless location&.house?
    self.penned = false unless pennable?
  end

  after_commit :broadcast

  # The newest report per subject: { subject_id => LocationReport }, with
  # `preload` loaded alongside (pet cards also say who reported it), from
  # `known` where it can be (ApplicationRecord.preload_from). It steps back
  # from the end of each subject's own reports, so it takes no longer as the
  # history grows (a MAX(id) per group reads all of it).
  def self.latest_for(household, subject_type, subject_ids, preload: :location, known: [])
    subjects = { "Pet" => Pet, "User" => User }.fetch(subject_type)
    newest = sanitize_sql_array([ <<~SQL.squish, { household: household.id, type: subject_type } ])
      (SELECT latest.id FROM location_reports latest
       WHERE latest.household_id = :household AND latest.subject_type = :type
         AND latest.subject_id = #{subjects.quoted_table_name}.id
       ORDER BY latest.id DESC LIMIT 1)
    SQL
    reports = where(id: subjects.where(id: subject_ids).select(Arel.sql(newest))).to_a
    preload_from(known, reports, preload).index_by(&:subject_id)
  end

  # While a synced calendar event at a place that isn't one of the
  # household's locations is on, whoever it's for is off property, with the
  # place as the note: reported once (ScheduleTickJob, every minute), as if
  # they'd tapped it themselves, and not if they've said where they are
  # since it started. When the event is over (or skipped, moved, made
  # private or given a location) its report is taken back, so they're where
  # they were before it, or wherever they've said since. Private events say
  # nothing.
  def self.report_calendar_outings!(now = Time.current)
    events = Task.open.timed.where.not(calendar_series_id: nil)
                 .where(location_id: nil, private: false).where.not(place: [ nil, "" ])
                 .where(starts_at: ..now)
                 .where("tasks.ends_at > :now OR (tasks.ends_at IS NULL AND tasks.starts_at > :earliest)",
                        now: now, earliest: now - Task::DEFAULT_LENGTH)
                 .includes(:household, assignments: :user).order(:starts_at).to_a
    where.not(task_id: nil).where.not(task_id: events.map(&:id)).includes(:household).find_each(&:destroy)
    events.each do |event|
      people = event.people
      latest = latest_for(event.household, "User", people.map(&:id))
      people.each do |person|
        next if latest[person.id]&.newer_than?(event)

        latest[person.id] = create(household: event.household, subject: person, reported_by: person, off_property: true, task: event,
                                   comment: event.place.truncate(COMMENT_MAX, separator: " ", omission: "…"))
      end
    end
  end

  def self.recent
    order(id: :desc).includes(:location, :reported_by)
  end

  def off_property?
    location.nil?
  end

  # "Still there": a new report repeating this one (place, spot, penned up),
  # so how fresh it looks is true again. The note stays with the report it
  # was left on.
  def confirm!(by, comment: nil)
    self.class.create!(household: household, subject: subject, location: location, off_property: off_property?,
                       spot: spot, penned: penned, reported_by: by, comment: comment)
  end

  # Whether this report says where they are rather than `current` (the
  # event or work block whose place would otherwise put them somewhere):
  # the newer one wins, so saying "I'm at X" mid-shift moves you, and a
  # shift that starts after your report still takes you to work.
  def newer_than?(current)
    current&.starts_at.nil? || created_at >= current.starts_at
  end

  def pennable?
    location&.house? && spot == "outside"
  end

  # "outside, penned up" / "inside" / "penned up" / nil.
  def spot_words
    [ spot, ("penned up" if penned?) ].compact.join(", ").presence
  end

  private

  def everything_in_household
    return if household.blank?

    if location && location.household_id != household_id
      errors.add(:location, "must be one of this household's locations")
    end
    in_household =
      case subject
      when Pet then subject.household_id == household_id
      when User then subject.member_of?(household)
      end
    errors.add(:subject, "must belong to this household") unless in_household
  end

  def broadcast
    if subject_type == "User"
      household.broadcast_member_cards([ subject_id ])
    end
    household.broadcast_refresh
  rescue StandardError => error
    Rails.logger.warn("Live update failed for location report #{id}: #{error.class}: #{error.message}")
  end
end
