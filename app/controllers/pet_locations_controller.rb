# "Report where": pick pets, pick a location, add a comment if you like.
class PetLocationsController < ApplicationController
  include HouseholdScoped

  # GET /pets/where(?pet_ids[]=..&location_id=..) preselects from a pet's
  # card or after adding a location.
  # The board (PetBoard). `pet_ids` (from a pet's card) are picked already,
  # ready for a tap on their new place.
  def new
    @selected = Array(params[:pet_ids]).map(&:to_i)
    load_choices
  end

  # A move from the board (where_board_controller.js, a turbo stream back:
  # just the flash, since the page morphs itself), or any other form.
  def create
    @check_in = PetCheckIn.new(check_in_params.merge(household: current_household, actor: current_user, kind: "location"))
    saved = @check_in.save
    if request.format.turbo_stream?
      message = saved ? @check_in.summary : @check_in.errors.full_messages.to_sentence
      render turbo_stream: turbo_stream.update("flash", helpers.flash_message(message, saved ? :notice : :alert)),
             status: saved ? :ok : :unprocessable_content
    elsif saved
      redirect_to pets_path, notice: @check_in.summary, status: :see_other
    else
      @selected = @check_in.pet_ids
      load_choices
      render :new, status: :unprocessable_content
    end
  end

  # How long after a move its note can still be added to that move rather
  # than to a fresh report of the same place.
  NOTE_WINDOW = 10.minutes

  # POST /pets/where/note: a note typed after the move it's about ("At the
  # vet"). Your own report from the last few minutes takes it; otherwise
  # the pet's latest place is reported again with it, as a person's note
  # is (PeopleController#locate). A turbo stream back: just the flash.
  def note
    pets = current_household.pets.here.where(id: Array(params[:pet_ids])).by_name.to_a
    latest = LocationReport.latest_for(current_household, "Pet", pets.map(&:id))
    noted = pets.select do |pet|
      report = latest[pet.id] or next false
      if report.reported_by_id == current_user.id && report.created_at > NOTE_WINDOW.ago
        report.update(comment: params[:comment])
      else
        report.confirm!(current_user, comment: params[:comment])
      end
    end
    message = noted.any? ? { notice: "Note saved for #{noted.map(&:name).to_sentence}." } : { alert: "Move a pet first, then add a note." }
    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.update("flash", helpers.flash_message(*message.to_a.first.reverse)) }
      format.html { redirect_to new_pet_location_path, **message, status: :see_other }
    end
  end

  # POST /pets/where/visibility: which pets the board shows (pets that never
  # move can leave it). Anyone in the household can change it, like the
  # rest of a pet's details.
  def visibility
    shown = Array(params[:shown_ids]).compact_blank.map(&:to_i)
    pets = current_household.pets.here
    pets.where(id: shown).where(on_where_page: false).find_each { |pet| pet.update!(on_where_page: true) }
    pets.where.not(id: shown).where(on_where_page: true).find_each { |pet| pet.update!(on_where_page: false) }
    redirect_to new_pet_location_path, notice: "Saved which pets show here.", status: :see_other
  end

  private

  def load_choices
    pets = current_household.pets.here.by_name.with_attached_photo.to_a
    @pets, @hidden = pets.partition(&:on_where_page?)
    @statuses = Pet.statuses(current_household, @pets)
    @board = PetBoard.new(@pets, @statuses, current_household.locations.in_display_order.with_attached_photo)
  end

  def check_in_params
    params.fetch(:check_in, {}).permit(:location_id, :new_location_name, :comment, :spot, :penned, :off_property, pet_ids: [])
  end
end
