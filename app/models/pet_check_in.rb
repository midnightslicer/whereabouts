# The "pick some pets, then say what happened" form behind both batch flows:
#
#   kind "location": the chosen pets are now at a location ("Report where"),
#                    or off property (`off_property`: no location at all)
#   kind "feeding":  the chosen pets were just fed ("Feed")
#
# One form object instead of logic in two controllers, so both flows validate
# and save the same way. Pet ids from another household are ignored.
class PetCheckIn
  include ActiveModel::Model

  KINDS = %w[location feeding].freeze

  attr_accessor :household, :actor, :kind, :location_id, :new_location_name, :comment, :spot, :penned, :off_property
  attr_reader :pet_ids

  validates :kind, inclusion: { in: KINDS }
  validates :comment, length: { maximum: LocationReport::COMMENT_MAX }
  validate :some_pets_chosen
  validate :location_chosen, if: -> { location? && !off_property? }

  def pet_ids=(ids)
    @pet_ids = Array(ids).compact_blank.map(&:to_i).uniq
  end

  def pet_ids
    @pet_ids || []
  end

  def location?
    kind == "location"
  end

  # Off the property (a walk, the vet, the groomer): a report with no place.
  def off_property?
    location? && ActiveModel::Type::Boolean.new.cast(off_property) == true
  end

  def penned?
    ActiveModel::Type::Boolean.new.cast(penned) || false
  end

  def pets
    @pets ||= household.pets.here.where(id: pet_ids).by_name.to_a
  end

  def location
    return @location if defined?(@location)
    return @location = nil if off_property?

    @location = Location.chosen(household, location_id, new_name: new_location_name, created_by: actor)
  end

  def save
    return false unless valid?

    ActiveRecord::Base.transaction do
      location.save! if location&.new_record?
      pets.each do |pet|
        if location?
          LocationReport.create!(household: household, subject: pet, location: location, off_property: off_property?,
                                 spot: spot, penned: penned?, reported_by: actor, comment: comment)
        else
          Feeding.create!(household: household, pet: pet, fed_by: actor, comment: comment)
        end
      end
    end
    notify_subscribers
    true
  end

  # "Rex and Bella are at the Yard." / "Rex is off property." / "Fed Rex."
  def summary
    names = pets.map(&:name).to_sentence
    if location?
      "#{names} #{pets.one? ? 'is' : 'are'} #{where_words}."
    else
      "Fed #{names}."
    end
  end

  private

  # One notification per follower per check-in ("Sam fed Rex and Bella"),
  # naming only the pets they follow, and none for whoever did it.
  def notify_subscribers
    PetSubscription.where(pet_id: pets.map(&:id)).where.not(user_id: actor&.id).includes(:user)
                   .group_by(&:user).each do |follower, subscriptions|
      followed = pets.select { |pet| subscriptions.any? { |s| s.pet_id == pet.id } }
      names = followed.map(&:name).to_sentence
      body =
        if location?
          "#{actor&.display_name || 'Someone'}: #{names} #{followed.one? ? 'is' : 'are'} #{where_words}"
        else
          "#{actor&.display_name || 'Someone'} fed #{names}"
        end
      body += " (#{comment})" if comment.present?
      routes = Rails.application.routes.url_helpers
      Notifier.notify(follower, category: "pets", title: body, household: household,
                                path: followed.one? ? routes.pet_path(followed.first) : routes.pets_path,
                                tag: "pets-#{kind}-#{followed.map(&:id).join('-')}")
    end
  rescue StandardError => error
    Rails.logger.warn("Pet notifications failed: #{error.class}: #{error.message}")
  end

  # "at the Yard (outside)" / "off property".
  def where_words
    return "off property" if off_property?

    "at #{location.name}#{" (#{spot_words})" if spot_words}"
  end

  # What the saved reports will say, after LocationReport drops what
  # doesn't apply here (inside/outside away from houses, penned anywhere but outside at a house).
  def spot_words
    return unless location? && location

    LocationReport.new(location: location, spot: spot, penned: penned?).tap(&:valid?).spot_words
  end

  def some_pets_chosen
    errors.add(:base, "Pick at least one pet.") if pets.empty?
  end

  def location_chosen
    return errors.add(:base, "Pick where they are.") unless location

    Location.new_location_errors(location).each { |message| errors.add(:base, message) }
  end
end
