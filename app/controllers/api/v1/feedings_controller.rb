# "Feed": record that pets were just fed. The same PetCheckIn the Feed
# page uses, so followers hear about it as they do from a tap.
module Api
  module V1
    class FeedingsController < BaseController
      before_action :require_change!, except: :index

      def index
        feedings = current_household.feedings.recent.limit(50)
        render json: { feedings: feedings.map { |feeding| feeding_json(feeding) } }
      end

      def create
        check_in = PetCheckIn.new(feeding_params.merge(household: current_household, actor: current_user, kind: "feeding"))
        raise Refused, check_in.errors.full_messages.to_sentence unless check_in.save

        check_in.pets.each do |pet|
          record_agent_action!("Fed", subject_type: "Feeding", subject_id: Feeding.latest_for([ pet.id ]).first.id, subject_label: pet.name)
        end
        render_done(check_in.summary, status: :created,
                    feedings: check_in.pets.map { |pet| feeding_json(Feeding.latest_for([ pet.id ]).first) })
      end

      # DELETE /feedings/:id: take back a meal recorded by mistake.
      def destroy
        feeding = find!(current_household.feedings, params[:id], "feeding")
        raise Refused.new("Only whoever recorded that meal, or an admin, can take it back.", status: :forbidden) \
          unless feeding.fed_by_id == current_user.id || current_user.admin?

        record_agent_action!("Removed meal", subject_type: "Feeding", subject_id: feeding.id, subject_label: feeding.pet&.name)
        feeding.destroy!
        render_done("Removed that meal.")
      end

      private

      def feeding_params
        params.permit(:comment, pet_ids: [])
      end
    end
  end
end
