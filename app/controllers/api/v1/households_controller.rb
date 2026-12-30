# GET /api/v1: where an agent starts. The household, who the key acts as
# and what it may do, and every person, pet and place with their ids, so
# most conversations need one more call at most. "My dog is home" needs
# the pets and places first: the agent picks (and asks, if it's unsure)
# before it reports anything.
module Api
  module V1
    class HouseholdsController < BaseController
      skip_before_action :authenticate!, only: :missing

      def show
        household = current_household
        members = household.board_members
        places = household.places
        pets = household.pets.here.by_name.to_a
        statuses = household.member_statuses(members: members, places: places)
        pet_statuses = Pet.statuses(household, pets, known: places)
        render json: {
          household: { id: household.id, name: household.name,
                       time_zone: (household.zone || Time.zone).tzinfo.name,
                       today: Date.current.iso8601, slug: household.slug },
          key: { name: api_key.name, can_change: api_key.can_change?, acts_as: current_user.display_name },
          skill: { version: AgentSkill.version, url: "#{AgentSkill.api_url(request.base_url)}/skill" },
          people: members.map { |user| person_json(user, status: statuses[user.id]) },
          pets: pets.map { |pet| pet_json(pet, status: pet_statuses[pet.id]) },
          locations: places.map { location_json(_1) }
        }
      end

      # Anything under /api/v1 that isn't a route.
      def missing
        render_error("There's no #{request.method} #{request.path}. The skill's reference lists every route.", :not_found)
      end
    end
  end
end
