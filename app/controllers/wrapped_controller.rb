# Whereabouts Wrapped (Wrapped): your own year, or someone else's once you
# have both watched your own. Anyone else's, or a year that isn't out, is a
# 404, so an address never says more than the mailboxes page does.
class WrappedController < ApplicationController
  include HouseholdScoped

  before_action :require_year

  layout "wrapped"

  def show
    person = params[:person_id] ? current_household.users.find_by(id: params[:person_id]) : current_user
    return not_found unless person && may_see?(person)

    @mine = person == current_user
    @story = Wrapped.new(current_household, @year).story(person)
    @mailboxes = mailboxes
    # A frozen year renders from its own templates; the rest from the current set.
    render template: "wrapped/#{@visuals[:dir]}/show" if @visuals
  end

  # The popup was closed: the banner takes over.
  def closed
    WrappedView.mark!(current_user, current_household, @year, :closed)
    head :no_content
  end

  # The banner was dismissed. It's still on the account page.
  def hidden
    WrappedView.mark!(current_user, current_household, @year, :hidden)
    redirect_to root_path, notice: "Your #{@year} Wrapped is on your account page whenever you want it.", status: :see_other
  end

  # Reached the last page: answers with the mailboxes, now that they open.
  def viewed
    WrappedView.mark!(current_user, current_household, @year, :viewed)
    render partial: "wrapped/#{visual_dir}mailboxes", locals: { mailboxes: mailboxes, year: @year }
  end

  private

  def require_year
    @year = params[:year].to_i
    not_found unless Wrapped.years_for(current_user, current_household).include?(@year)
    # The look the year arrived in (Wrapped.visuals): its own templates and
    # stylesheet (the layout links it), or the current set.
    @visuals = Wrapped.visuals(@year)
    @wrapped_stylesheet = @visuals ? @visuals[:stylesheet] : "wrapped"
  end

  def visual_dir = @visuals ? "#{@visuals[:dir]}/" : ""

  def may_see?(person)
    return true if person == current_user

    [ current_user, person ].all? { |user| WrappedView.viewed?(user, current_household, @year) } &&
      Wrapped.years_for(person, current_household).include?(@year)
  end

  # Everyone who has one this year: [person, watched theirs?].
  def mailboxes
    viewed = WrappedView.where(household: current_household, year: @year).where.not(viewed_at: nil).pluck(:user_id).to_set
    joined = current_household.household_memberships.pluck(:user_id, :created_at).to_h
    zone = current_household.zone || Time.zone
    current_household.users.with_attached_avatar.order(:display_name)
                     .select { |person| joined[person.id].in_time_zone(zone).year <= @year }
                     .map { |person| [ person, viewed.include?(person.id) ] }
  end
end
