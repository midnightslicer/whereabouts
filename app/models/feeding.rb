# One meal for one pet.
class Feeding < ApplicationRecord
  belongs_to :household
  belongs_to :pet
  belongs_to :fed_by, class_name: "User", optional: true

  validates :comment, length: { maximum: LocationReport::COMMENT_MAX }
  validate :pet_in_household, on: :create

  normalizes :comment, with: ->(comment) { comment.squish.presence }

  # "Today" is the viewer's day (Time.zone is set per request from the
  # browser; see ApplicationController#use_browser_time_zone).
  scope :today, -> { where(created_at: Time.zone.now.beginning_of_day..) }
  scope :recent, -> { order(id: :desc).includes(:fed_by) }

  # Each pet's newest meal, found from the end of its own meals (the index
  # on pet and time), however long the history is.
  scope :latest_for, ->(pet_ids) {
    where(id: Pet.where(id: pet_ids).select(Arel.sql(<<~SQL.squish)))
      (SELECT latest.id FROM feedings latest WHERE latest.pet_id = pets.id
       ORDER BY latest.created_at DESC, latest.id DESC LIMIT 1)
    SQL
  }

  after_commit { household.broadcast_refresh }

  private

  def pet_in_household
    errors.add(:pet, "must belong to this household") if pet && pet.household_id != household_id
  end
end
