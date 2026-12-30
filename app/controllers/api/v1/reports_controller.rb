# "Report where", in bulk: pick pets, then a place (or off property).
# The same PetCheckIn the Where board uses, so a batch saves and notifies
# followers exactly as a tap would. Single pets also have
# POST /api/v1/pets/:id/reports; people report themselves at
# POST /api/v1/people/me/location.
module Api
  module V1
    class ReportsController < BaseController
      before_action :require_change!

      def create
        check_in = PetCheckIn.new(report_params.merge(household: current_household, actor: current_user, kind: "location"))
        raise Refused, check_in.errors.full_messages.to_sentence unless check_in.save

        latest = LocationReport.latest_for(current_household, "Pet", check_in.pets.map(&:id))
        check_in.pets.each do |pet|
          record_agent_action!("Reported where", subject_type: "LocationReport", subject_id: latest[pet.id].id, subject_label: pet.name)
        end
        render_done(check_in.summary, reports: check_in.pets.map { |pet| report_json(latest[pet.id]) })
      end

      # DELETE /reports/:id: take back a report made by mistake; the one
      # before it becomes current again. Only who made it, or an admin.
      def destroy
        report = find!(current_household.location_reports, params[:id], "report")
        raise Refused.new("Only whoever made that report, or an admin, can take it back.", status: :forbidden) \
          unless report.reported_by_id == current_user.id || current_user.admin?

        record_agent_action!("Removed report", subject_type: "LocationReport", subject_id: report.id, subject_label: report.subject&.name)
        report.destroy!
        render_done("Removed that report.")
      end

      private

      def report_params
        params.permit(:location_id, :comment, :spot, :penned, :off_property, pet_ids: [])
      end
    end
  end
end
