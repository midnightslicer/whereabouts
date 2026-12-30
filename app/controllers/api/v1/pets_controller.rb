# Pets: where they are and how fed they are, adding and editing them, and
# the batch "report where" flow. A pet's "remove" archives it (history
# survives), as on the pages. Away/back is for pets we sit (visitors).
module Api
  module V1
    class PetsController < BaseController
      before_action :require_change!, except: [ :index, :show ]
      before_action :set_pet, only: [ :show, :update, :destroy, :away, :back, :seen, :reports ]

      def index
        pets = current_household.pets.here.by_name.with_attached_photo.to_a
        statuses = Pet.statuses(current_household, pets)
        render json: { pets: pets.map { |pet| pet_json(pet, status: statuses[pet.id]) },
                       away: current_household.pets.away.by_name.map { |pet| pet_json(pet) } }
      end

      def show
        render json: pet_json(@pet, status: @pet.status).merge(
          history: (@pet.location_reports.recent.limit(15) + @pet.feedings.recent.limit(15))
                     .sort_by(&:created_at).reverse.first(15).map do |entry|
            entry.is_a?(LocationReport) ? report_json(entry) : feeding_json(entry)
          end
        )
      end

      def create
        pet = current_household.pets.new(pet_params.merge(created_by: current_user))
        assign_home(pet)
        pet.save!
        record_agent_action!("Added pet", subject_type: "Pet", subject_id: pet.id, subject_label: pet.name)
        render_done("Added #{pet.name}.", status: :created, pet: pet_json(pet))
      end

      def update
        @pet.assign_attributes(pet_params)
        assign_home(@pet)
        @pet.save!
        record_agent_action!("Edited pet", subject_type: "Pet", subject_id: @pet.id, subject_label: @pet.name)
        render_done("Saved #{@pet.name}.", pet: pet_json(@pet))
      end

      # "Remove": archived, kept for history.
      def destroy
        raise Refused.new("Only whoever added #{@pet.name} or an admin can remove them.", status: :forbidden) \
          unless @pet.created_by_id == current_user.id || current_user.admin?

        record_agent_action!("Removed pet", subject_type: "Pet", subject_id: @pet.id, subject_label: @pet.name)
        @pet.archive!
        render_done("Removed #{@pet.name}. Their history is kept.")
      end

      # POST /pets/:id/away: a pet we sit is not here for now.
      def away
        raise Refused, "Only pets you sit can be marked away." unless @pet.visitor?

        record_agent_action!("Marked away", subject_type: "Pet", subject_id: @pet.id, subject_label: @pet.name)
        @pet.leave!
        render_done("#{@pet.name} is marked away.")
      end

      def back
        raise Refused, "#{@pet.name} is already here." unless @pet.away?

        record_agent_action!("Back here", subject_type: "Pet", subject_id: @pet.id, subject_label: @pet.name)
        @pet.arrive!
        render_done("#{@pet.name} is back.")
      end

      # POST /pets/:id/seen: still where they were last reported.
      def seen
        report = @pet.status.report
        raise Refused, "Nobody's said where #{@pet.name} is yet." if report.nil? || @pet.away?

        confirmed = report.confirm!(current_user)
        record_agent_action!("Confirmed seen", subject_type: "LocationReport", subject_id: confirmed.id, subject_label: @pet.name)
        render_done("#{@pet.name} is still #{report.off_property? ? 'off property' : "at #{report.location.name}"}.",
                    report: report_json(report))
      end

      # POST /pets/:id/reports: report one pet where it is (the batch form
      # is POST /api/v1/reports, below, for several at once).
      def reports
        check_in = PetCheckIn.new(report_params.merge(household: current_household, actor: current_user, kind: "location", pet_ids: [ @pet.id ]))
        raise Refused, check_in.errors.full_messages.to_sentence unless check_in.save

        latest = LocationReport.latest_for(current_household, "Pet", [ @pet.id ])[@pet.id]
        record_agent_action!("Reported where", subject_type: "LocationReport", subject_id: latest.id, subject_label: @pet.name)
        render_done(check_in.summary, report: report_json(latest))
      end

      private

      def set_pet
        @pet = find!(current_household.pets, params[:id], "pet")
      end

      def pet_params
        params.permit(:name, :species, :birthday, :meals_per_day, :feeding_notes, :visitor, :on_wall, :on_where_page)
      end

      # `home_id` is an existing household location, or blank for none.
      def assign_home(pet)
        return if params[:home_id].blank?

        pet.home = find!(current_household.locations, params[:home_id], "location")
      end

      def report_params
        params.permit(:location_id, :comment, :spot, :penned, :off_property)
      end
    end
  end
end
