# The household wall (kiosk view) for a wall-mounted tablet. It shows where
# everyone is, so it needs a signed-in member of the household: the slug in
# the URL only says which household's wall, and is no credential. A
# wall-mounted tablet stays signed in (remember-me), and signing in sends you
# back here. Not a member, or an unknown slug -> 404.
class WallsController < ApplicationController
  before_action :authenticate_user!

  def show
    @household = wall_household
    return not_found unless @household

    @members = @household.board_members
    places = @household.places
    @statuses = @household.member_statuses(members: @members, places: places)
    @pets = @household.pets.here.where(on_wall: true).by_name.with_attached_photo.to_a
    @pet_statuses = Pet.statuses(@household, @pets, known: places + @members)
    @sections = Whereabouts.new(places, members: @members, statuses: @statuses,
                                        pets: @pets, pet_statuses: @pet_statuses).sections
    render layout: "wall"
  end

  private

  def wall_household
    return @wall_household if defined?(@wall_household)

    @wall_household = current_households.find { |household| household.slug == params[:slug].to_s }
  end

  # The wall runs on its household's clock too.
  def time_zone_household
    wall_household
  end

  def kiosk?
    true
  end
end
