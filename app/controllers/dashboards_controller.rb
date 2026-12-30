class DashboardsController < ApplicationController
  before_action :authenticate_user!

  def show
    return render(:no_household) unless current_household

    @household = current_household
    @members = @household.board_members
    places = @household.places
    @statuses = @household.member_statuses(members: @members, places: places)
    @checklist = GettingStarted.new(current_user, @household, members: @members)
    @pets = @household.pets.here.by_name.with_attached_photo.to_a
    @pet_statuses = Pet.statuses(@household, @pets, known: places + @members)
    # Where everyone is, with where you are on top.
    @sections = Whereabouts.new(places, members: @members, statuses: @statuses, pets: @pets, pet_statuses: @pet_statuses)
                           .sections(first: current_user)
    @wrapped = Wrapped.invitation_for(current_user, @household)
  end

  # POST /getting_started/dismiss
  def dismiss_checklist
    current_user.update_column(:onboarding_dismissed_at, Time.current)
    redirect_to root_path, status: :see_other
  end

  # POST /getting_started/skip/:step ("I don't have a work schedule", "Skip email", "I don't have a calendar").
  def skip_step
    case params[:step]
    when "work" then current_user.update_column(:work_schedule_skipped_at, Time.current)
    when "calendar" then current_user.update_column(:calendar_sync_skipped_at, Time.current)
    when "email"
      return not_found unless current_user.admin?

      current_user.update_column(:email_setup_skipped_at, Time.current)
    else return not_found
    end
    redirect_back_or_to root_path, status: :see_other
  end

  # POST /getting_started/wall_link: checks off the wall step and shows the link.
  def open_wall_link
    return not_found unless current_user.admin? && current_household

    current_user.update_column(:wall_link_opened_at, Time.current)
    redirect_to edit_admin_household_path(current_household), status: :see_other
  end
end
