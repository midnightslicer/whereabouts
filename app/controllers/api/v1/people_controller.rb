# People: who is where and how reachable, and the key's person's own
# "I'm at" and "I'm" chips. Reporting is only ever about the key's person,
# as on the pages: an agent never moves someone else, and never takes a
# person from params. (A household member's day is readable, so an agent
# can answer "where is Sam?".)
module Api
  module V1
    class PeopleController < BaseController
      before_action :require_change!, except: [ :index, :show ]

      def index
        members = current_household.board_members
        places = current_household.places
        statuses = current_household.member_statuses(members: members, places: places)
        render json: { people: members.map { |user| person_json(user, status: statuses[user.id]) } }
      end

      def show
        person = member!(params[:id])
        places = current_household.places
        schedule = PersonSchedule.new(current_household, person, viewer: current_user, places: places)
        status = current_household.member_statuses(members: [ person ], places: places)[person.id]
        render json: schedule_json(person, schedule, status: status)
      end

      # POST /people/me/location: "I'm at the Yard" / off property, with a
      # comment. Only the key's person. A `location_id` of a household
      # place, or `off_property: true`, or `comment` alone to leave a note
      # at where they already are (as the note box under the chips).
      def locate
        off_property = boolean_param(:off_property)
        location = off_property ? nil : resolve_location(params[:location_id])
        report = LocationReport.new(household: current_household, subject: current_user, reported_by: current_user,
                                    location: location, comment: params[:comment], off_property: off_property)
        if params.key?(:comment) && location.nil? && !off_property
          report.location = LocationReport.latest_for(current_household, "User", [ current_user.id ])[current_user.id]&.location
          report.off_property = report.location.nil?
        end
        report.save!
        record_agent_action!("Reported location", subject_type: "LocationReport", subject_id: report.id,
                             subject_label: report.off_property? ? "Off property" : report.location.name)
        render_done(report.off_property? ? "You're off property." : "You're at #{report.location.name}.",
                    report: report_json(report.reload))
      end

      # POST /people/me/status: availability free / text / busy (12 hours),
      # or availability "clear" to go back to what the schedule says.
      def set_status
        raise Refused, 'availability must be free, text, busy, or "clear".' unless %w[free text busy clear].include?(params[:availability].to_s)

        if params[:availability] == "clear"
          if (active = StatusUpdate.active_for_user(current_user))
            current_user.status_updates.create!(availability: active.availability, expires_at: Time.current)
            current_user.broadcast_card
          end
          return render_done("Back to your schedule.")
        end

        update = current_user.status_updates.new(availability: params[:availability])
        update.save!
        record_agent_action!("Set status", subject_type: "StatusUpdate", subject_id: update.id, subject_label: update.availability)
        current_user.broadcast_card
        render_done("You're #{update.availability} until #{update.expires_at.strftime('%-l:%M %p')}.")
      end

      private

      # An existing household location, or nil when none was sent.
      def resolve_location(id)
        return nil if id.blank?

        find!(current_household.locations, id, "location")
      end
    end
  end
end
