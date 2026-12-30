# Days off: your own, or (for an admin) anyone in the household's, as on
# the work schedule page. `user_id` naming someone else needs an admin;
# anyone else naming another person gets a 404.
module Api
  module V1
    class DaysOffController < BaseController
      before_action :require_change!, except: :index

      def index
        render json: { days_off: managed_person.days_off.upcoming.map do |off|
          { id: off.id, user_id: off.user_id, starts_on: off.starts_on.iso8601, ends_on: off.ends_on.iso8601, note: off.note.presence }
        end }
      end

      def create
        day_off = managed_person.days_off.new(day_off_params)
        day_off.starts_on ||= Date.current
        day_off.ends_on ||= day_off.starts_on
        day_off.save!
        record_agent_action!("Added day off", subject_type: "DayOff", subject_id: day_off.id, subject_label: managed_person.display_name)
        render_done("Days off saved.", status: :created, day_off: day_off_json(day_off))
      end

      def destroy
        day_off = managed_person.days_off.find_by(id: params[:id])
        raise Refused.new("No day off #{params[:id]}.", status: :not_found) unless day_off

        record_agent_action!("Removed day off", subject_type: "DayOff", subject_id: day_off.id, subject_label: managed_person.display_name)
        day_off.destroy!
        render_done("Day off removed.")
      end

      private

      def managed_person
        @managed_person ||= begin
          id = params[:user_id].to_s
          if id.blank? || id == current_user.id.to_s then current_user
          elsif current_user.admin? then member!(id)
          else raise Refused.new("No person #{id} in this household.", status: :not_found)
          end
        end
      end

      def day_off_params
        { starts_on: date_param(:starts_on), ends_on: date_param(:ends_on), note: params[:note].presence }
      end

      def day_off_json(off)
        { id: off.id, user_id: off.user_id, starts_on: off.starts_on.iso8601, ends_on: off.ends_on.iso8601, note: off.note.presence }
      end
    end
  end
end
