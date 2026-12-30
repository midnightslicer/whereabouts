# The API people's own agents use (the skill from the Agents page teaches
# them it). A key (ApiKey) in `Authorization: Bearer wa_…` reaches one
# household, as the person who made it; everything is looked up through
# that household, so another household's things are 404s, as on the pages
# (the one rule, AGENTS.md). JSON in and out.
#
# The same models and validations as the pages do the work, so the API
# can't make anything the pages couldn't. It doesn't reach invitations,
# anyone's account, calendars or work hours (those belong to the person
# and their own apps). People report only themselves, as on the pages:
# an agent acts as its person, never as someone else.
module Api
  module V1
    class BaseController < ActionController::API
      # A request that can't be done: said back as {"error": "…"}.
      class Refused < StandardError
        attr_reader :status

        def initialize(message, status: :unprocessable_content)
          super(message)
          @status = status
        end
      end

      before_action :authenticate!
      # Which skill goes with this API, on every answer: an agent whose copy
      # says otherwise fetches GET /api/v1/skill (AgentSkill).
      before_action { response.headers["X-Skill-Version"] = AgentSkill.version }
      around_action :use_household_time_zone
      rate_limit to: 600, within: 10.minutes, by: -> { @api_key&.id || request.remote_ip },
                 with: -> { render_error("That's a lot of requests at once. Wait a few minutes and try again.", :too_many_requests) }

      rescue_from Refused do |error|
        render_error(error.message, error.status)
      end
      rescue_from ActiveRecord::RecordInvalid do |error|
        render json: { error: "Nothing was saved: #{error.record.errors.full_messages.to_sentence}.",
                       errors: error.record.errors.full_messages }, status: :unprocessable_content
      end
      rescue_from ActionController::ParameterMissing do |error|
        render_error("Missing #{error.param}.", :unprocessable_content)
      end
      rescue_from ActionDispatch::Http::Parameters::ParseError do
        render_error("The request body isn't JSON we can read.", :bad_request)
      end

      private

      attr_reader :api_key

      def current_household = api_key.household
      def current_user = api_key.user
      # What the household calls what this key does: "Hermes reported Rex at the Yard".
      def agent_name = api_key.name

      def authenticate!
        token = request.authorization.to_s[/\ABearer\s+(\S+)\z/i, 1]
        @api_key = ApiKey.authenticate(token)
        unless @api_key
          response.headers["WWW-Authenticate"] = 'Bearer realm="Whereabouts"'
          message = token ? "That key doesn't work: it was turned off, or its person left the household. Make a new one on the Agents page." :
                            "Send a key from the Agents page as Authorization: Bearer wa_…"
          return render_error(message, :unauthorized)
        end

        api_key.touch_used!
        Current.user = current_user
        Current.household = current_household
      end

      # On the household's clock, so "today" is everyone's today.
      def use_household_time_zone(&)
        Time.use_zone(@api_key&.household&.zone || Time.zone_default, &)
      end

      def require_change!
        return if api_key.can_change?

        raise Refused.new("This key can only read. Make one that can change the household on the Agents page.", status: :forbidden)
      end

      # History that this went through an agent: the human (`current_user`,
      # the key's owner) did it, and `agent_name` only says how. Best
      # effort: a failed log must never undo a saved change.
      def record_agent_action!(action, subject_type: nil, subject_id: nil, subject_label: nil)
        AgentAction.create!(household: current_household, user: current_user, api_key: api_key,
                            agent_name: agent_name, action: action,
                            subject_type: subject_type&.to_s, subject_id: subject_id, subject_label: subject_label)
      rescue StandardError => error
        Rails.logger.warn("Agent action log failed: #{error.class}: #{error.message}")
      end

      def render_error(message, status)
        render json: { error: message }, status: status
      end

      # What happened, by name, plus whatever the agent needs next.
      def render_done(message, status: :ok, **body)
        render json: { message: message, **body }, status: status
      end

      # ----- Reading what was sent -----

      def find!(scope, id, what)
        found = scope.loaded? ? scope.find { _1.id == id.to_s.to_i } : scope.find_by(id: id)
        found or raise Refused.new("No #{what} #{id} in this household.", status: :not_found)
      end

      def boolean_param(name)
        ActiveModel::Type::Boolean.new.cast(params[name]) || false
      end

      # A date like "2026-12-24", or nil when blank.
      def date_param(name)
        value = params[name]
        return nil if value.blank?

        Date.iso8601(value.to_s)
      rescue Date::Error
        raise Refused, "#{name} isn't a date like 2026-12-24."
      end

      # A time like "2026-12-24T17:00:00" (household clock if no offset).
      def datetime_param(name)
        value = params[name]
        return nil if value.blank?

        Time.zone.parse(value.to_s)
      rescue ArgumentError
        raise Refused, "#{name} isn't a time like 2026-12-24T17:00:00."
      end

      # An id list from `ids` or `*_ids`, as integers, blanks dropped.
      def id_list(name)
        Array(params[name]).compact_blank.map(&:to_i).uniq
      end

      # A person in this household, by id, or a 404.
      def member!(id)
        find!(current_household.users, id, "person")
      end

      # ----- What's sent back -----

      def person_json(user, status: nil, where: nil)
        {
          id: user.id, name: user.display_name, admin: user.admin?,
          home_id: (user.home_in(current_household)&.id),
          availability_now: (availability_now_json(status) if status),
          now: (task_json(status[:current]) if status && status[:current]),
          next: (task_json(status[:next]) if status && status[:next]),
          off_today: !!(status && status[:off]),
          where: (report_json(where) if where),
          at_location_id: (status[:at]&.id if status),
          away: !!(status && status[:away])
        }.compact
      end

      def availability_now_json(status)
        thing = status[:set] || status[:current]
        thing ? { availability: thing.availability, source: status[:set] ? "set" : "schedule",
                  until: (status[:set]&.expires_at&.iso8601) } : { availability: "free", source: "default" }
      end

      def pet_json(pet, status: nil)
        {
          id: pet.id, name: pet.name, species: pet.species, birthday: pet.birthday&.iso8601,
          meals_per_day: pet.meals_per_day, feeding_notes: pet.feeding_notes.presence,
          home_id: pet.home_id, visitor: pet.visitor?, away: pet.away?,
          on_where_page: pet.on_where_page?, on_wall: pet.on_wall?,
          where: (report_json(status.report) if status&.report),
          fed_today: (status&.fed_today if status),
          last_feeding_at: (status&.last_feeding&.created_at&.iso8601 if status),
          fed_state: (status&.fed_state&.to_s if status && status.tracks_meals?)
        }.compact
      end

      def location_json(location)
        { id: location.id, name: location.name, kind: location.kind, house: location.house? }
      end

      def report_json(report)
        return nil unless report

        { id: report.id, subject_type: report.subject_type.downcase, subject_id: report.subject_id,
          location_id: report.location_id, location: (report.location&.name),
          off_property: report.off_property?, spot: report.spot, penned: report.penned?,
          comment: report.comment.presence, reported_by_id: report.reported_by_id,
          reported_by: (report.reported_by&.display_name), reported_at: report.created_at.iso8601 }
      end

      def feeding_json(feeding)
        { id: feeding.id, pet_id: feeding.pet_id, comment: feeding.comment.presence,
          fed_by_id: feeding.fed_by_id, fed_by: (feeding.fed_by&.display_name),
          fed_at: feeding.created_at.iso8601 }
      end

      def task_json(task, viewer: current_user)
        return nil unless task

        {
          id: task.id, title: task.title_for(viewer), private: task.private?,
          status: task.status, timed: task.timed?,
          starts_at: task.starts_at&.iso8601, ends_at: task.finishes_at&.iso8601,
          due_on: task.due_on&.iso8601, place: task.place_name.presence,
          location_id: task.location_id, description: task.description.presence,
          availability: task.availability, follow_up: task.follow_up?,
          recurrence_interval: (task.recurrence_interval if task.recurs_no_recurrence? == false),
          started_at: task.started_at&.iso8601, finished_at: task.finished_at&.iso8601,
          created_by_id: task.created_by_id, calendar: task.calendar?,
          people: task.assignments.reject(&:declined?).map { |a| { id: a.user_id, name: a.user&.display_name, status: a.status } }
        }.compact
      end

      # The key's person's own day, as the Schedule shows it, with titles
      # redacted for whoever is looking (the key's person).
      def schedule_json(person, schedule, status: nil)
        {
          person: person_json(person, status: status),
          now: (task_json(schedule.now) if schedule.now),
          todos: schedule.todos.map { task_json(_1) },
          today: schedule.today.map { task_json(_1) },
          later: schedule.later.map { task_json(_1) },
          later_count: schedule.later_count,
          done: schedule.done.map { task_json(_1) },
          waiting: schedule.waiting.map { task_json(_1) },
          following: schedule.following.map { task_json(_1) },
          work_today: (work_json(schedule.work) if schedule.work),
          off_today: (schedule.off ? { starts_on: schedule.off.starts_on.iso8601, ends_on: schedule.off.ends_on.iso8601, note: schedule.off.note.presence } : nil),
          days_off: schedule.days_off.map { { starts_on: _1.starts_on.iso8601, ends_on: _1.ends_on.iso8601, note: _1.note.presence } }
        }.compact
      end

      def work_json(work)
        { title: "Work", starts_at: work.starts_at.iso8601, ends_at: work.finishes_at.iso8601,
          place: work.place.presence, location_id: work.location&.id }
      end
    end
  end
end
