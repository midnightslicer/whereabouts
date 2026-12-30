# Places: houses, yards, pastures… where pets and people can be. A place's
# "remove" archives it (reports and events keep pointing at it), as on
# the pages.
module Api
  module V1
    class LocationsController < BaseController
      before_action :require_change!, except: [ :index, :show ]
      before_action :set_location, only: [ :show, :update, :destroy ]

      def index
        render json: { locations: current_household.places.map { |location| location_json(location).merge(here: here_now(location)) } }
      end

      def show
        render json: location_json(@location).merge(here: here_now(@location))
      end

      def create
        location = current_household.locations.new(location_params.merge(created_by: current_user))
        location.save!
        record_agent_action!("Added place", subject_type: "Location", subject_id: location.id, subject_label: location.name)
        render_done("Added #{location.name}.", status: :created, location: location_json(location))
      end

      def update
        @location.update!(location_params)
        record_agent_action!("Edited place", subject_type: "Location", subject_id: @location.id, subject_label: @location.name)
        render_done("Saved #{@location.name}.", location: location_json(@location))
      end

      def destroy
        raise Refused.new("Only whoever added #{@location.name} or an admin can remove it.", status: :forbidden) \
          unless @location.created_by_id == current_user.id || current_user.admin?

        record_agent_action!("Removed place", subject_type: "Location", subject_id: @location.id, subject_label: @location.name)
        @location.archive!
        render_done("Removed #{@location.name}. Reports that mention it keep it.")
      end

      private

      def set_location
        @location = find!(current_household.locations, params[:id], "location")
      end

      def location_params
        params.permit(:name, :kind)
      end

      # Who's there right now: people whose current event puts them here,
      # else their last report, and pets by their last report.
      def here_now(location)
        members = current_household.board_members
        statuses = current_household.member_statuses(members: members)
        people = members.select { |user| status = statuses[user.id]; status[:at]&.id == location.id || status[:location]&.location_id == location.id }
        pets = current_household.pets.here.select { |pet| pet.status.report&.location_id == location.id }
        { people: people.map { |user| { id: user.id, name: user.display_name } },
          pets: pets.map { |pet| { id: pet.id, name: pet.name } } }
      end
    end
  end
end
