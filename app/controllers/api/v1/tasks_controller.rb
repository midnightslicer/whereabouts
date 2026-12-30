# The Schedule: to-dos and events. Same rules as the pages: whoever it's
# for starts, finishes, skips or brings it back; whoever added it (or an
# admin) edits or deletes it; private items show only "Busy" to anyone
# but their people and creator. Calendar copies keep their title and time
# from the calendar, so they aren't edited or deleted here.
#
# Times are ISO 8601 on the household's clock. A to-do has `due_on` (or no
# time at all); an event has `starts_at` (and `ends_at`, one hour if
# omitted). `place` names a household location when it matches one, else
# it's a typed place. `person_ids` is who it's for: omitted means just the
# key's person, an empty list means for anyone.
module Api
  module V1
    class TasksController < BaseController
      before_action :require_change!, except: [ :index, :show ]
      before_action :set_task, only: [ :show, :update, :destroy, :start, :pause, :complete, :cancel, :reopen, :accept, :decline ]

      def index
        current_household.roll_recurring_events!
        tasks = current_household.tasks
        tasks = tasks.where("title LIKE ?", "%#{params[:search]}%") if params[:search].present?
        tasks = tasks.where(status: params[:status]) if params[:status].present? && Task.statuses.key?(params[:status].to_s)
        tasks = tasks.where(starts_at: (date_param(:from)..)) if params.key?(:from) && params[:from].present?
        tasks = tasks.where("COALESCE(ends_at, starts_at) <= ?", date_param(:to).end_of_day) if params.key?(:to) && params[:to].present?
        tasks = tasks.where(id: TaskAssignment.where(user_id: member!(params[:person]).id).select(:task_id)) if params[:person].present?
        tasks = tasks.order(:starts_at, :id).limit(200).to_a
        # Private to-dos are not visible at all to others; private events
        # show as "Busy" (title_for), as on the Schedule.
        tasks.select! { |task| task.timed? || task.visible_to?(current_user) }
        render json: { tasks: tasks.map { task_json(_1) } }
      end

      def show
        render json: task_json(@task)
      end

      def create
        task = current_household.tasks.new(task_attributes.merge(created_by: current_user))
        assigner = nil
        saved = Task.transaction do
          task.save && (assigner = TaskAssigner.new(task, actor: current_user).assign(person_ids))
        end
        raise Refused, task.errors.full_messages.to_sentence unless saved

        record_agent_action!("Created", subject_type: "Task", subject_id: task.id, subject_label: task.title)
        render_done(assigner.summary, status: :created, task: task_json(task.reload))
      end

      def update
        refuse_calendar!
        raise Refused.new("Only whoever added it, whoever it's for, or an admin can edit it.", status: :forbidden) \
          unless @task.editable_by?(current_user)

        @task.assign_attributes(task_attributes)
        assigner = nil
        saved = Task.transaction do
          @task.save && (assigner = TaskAssigner.new(@task, actor: current_user)
                                   .assign(person_ids, retimed: @task.saved_change_to_starts_at? || @task.saved_change_to_ends_at?))
        end
        raise Refused, @task.errors.full_messages.to_sentence unless saved

        record_agent_action!("Edited", subject_type: "Task", subject_id: @task.id, subject_label: @task.title)
        render_done(assigner.summary, task: task_json(@task.reload))
      end

      def destroy
        refuse_calendar!
        raise Refused.new("Only whoever added it, whoever it's for, or an admin can delete it.", status: :forbidden) \
          unless @task.editable_by?(current_user)

        title = @task.title_for(current_user)
        record_agent_action!("Deleted", subject_type: "Task", subject_id: @task.id, subject_label: @task.title)
        @task.destroy!
        render_done("Deleted #{title}.")
      end

      def start = transition(@task.start!, "Started #{@task.title_for(current_user)}.", action: "Started")
      def pause = transition(@task.pause!, "Paused #{@task.title_for(current_user)}.", action: "Paused")
      def complete = transition(@task.complete!, "Done: #{@task.title_for(current_user)}.", action: "Finished")
      def cancel = transition(@task.cancel!, "Skipped #{@task.title_for(current_user)}.", action: "Skipped")
      def reopen = transition(@task.reopen!, "#{@task.title_for(current_user)} is back on the list.", action: "Brought back")

      def accept = respond_to_invite("accepted", "You're on #{@task.title_for(current_user)}.")
      def decline = respond_to_invite("declined", "Declined #{@task.title_for(current_user)}.")

      private

      def set_task
        @task = current_household.tasks.find_by(id: params[:id])
        raise Refused.new("No task #{params[:id]} in this household.", status: :not_found) unless @task&.visible_to?(current_user)
      end

      def refuse_calendar!
        return unless @task.calendar?

        raise Refused, "That's from #{@task.created_by&.display_name || 'someone'}'s calendar: only they can change it, on the calendar page. " \
                       "The API can't edit synced events."
      end

      # Whoever it's for does it (anyone, if it's for anyone): adding it
      # for someone doesn't let you check it off for them.
      def transition(changed, message, action:)
        raise Refused.new("Only the person it's for can do that.", status: :forbidden) unless @task.doable_by?(current_user)

        raise Refused, "#{@task.title_for(current_user)} is already #{@task.status}." unless changed

        record_agent_action!(action, subject_type: "Task", subject_id: @task.id, subject_label: @task.title)
        render_done(message, task: task_json(@task.reload))
      end

      def respond_to_invite(status, message)
        assignment = @task.assignment_for(current_user) or raise Refused.new("No task #{params[:id]} in this household.", status: :not_found)

        assignment.update!(status: status, responded_at: Time.current, conflict_note: (assignment.conflict_note if status == "pending"))
        record_agent_action!(status == "accepted" ? "Accepted" : "Declined", subject_type: "Task", subject_id: @task.id, subject_label: @task.title)
        if (creator = @task.created_by) && creator != current_user
          Notifier.notify(creator, category: "replies", title: "#{current_user.display_name} #{status == 'accepted' ? 'accepted' : 'declined'} #{@task.title_for(creator)}",
                                       path: Rails.application.routes.url_helpers.task_path(@task),
                                       household: current_household, tag: "task-#{@task.id}-reply")
        end
        render_done(message, task: task_json(@task.reload))
      end

      # Who it's for: `person_ids` when sent (empty = anyone), else just
      # the key's person. Unknown ids are a 404, not a silent drop.
      def person_ids
        return [ current_user.id ] unless params.key?(:person_ids)

        ids = id_list(:person_ids)
        ids.each { |id| member!(id) }
        ids
      end

      def task_attributes
        attrs = {}
        %i[title description place].each { |key| attrs[key] = params[key] if params.key?(key) }
        if params.key?(:availability)
          raise Refused, "availability must be free, text or busy." unless %w[free text busy].include?(params[:availability].to_s)

          attrs[:availability] = params[:availability].to_s
        end
        attrs[:private] = boolean_param(:private) if params.key?(:private)
        attrs[:follow_up] = boolean_param(:follow_up) if params.key?(:follow_up)
        if params.key?(:recurrence_interval)
          value = params[:recurrence_interval].to_s
          raise Refused, "recurrence_interval must be daily, weekly, biweekly, monthly or none." \
            unless value == "none" || Task.recurrence_intervals.key?(value)

          attrs[:recurrence_interval] = value == "none" ? "" : value
        end
        if params.key?(:starts_at)
          attrs[:starts_at] = datetime_param(:starts_at)
          attrs[:ends_at] = datetime_param(:ends_at) || (attrs[:starts_at] && attrs[:starts_at] + Task::DEFAULT_LENGTH)
          attrs[:due_on] = nil
        elsif params.key?(:due_on)
          attrs[:starts_at] = nil
          attrs[:ends_at] = nil
          attrs[:due_on] = date_param(:due_on)
        end
        if params.key?(:location_id)
          attrs[:location_id] = params[:location_id].presence ? find!(current_household.locations, params[:location_id], "location").id : nil
        end
        attrs
      end
    end
  end
end
