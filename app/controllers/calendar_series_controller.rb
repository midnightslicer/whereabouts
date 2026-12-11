# One event of your synced calendar, and every date of it: how reachable
# you are during it, where it puts you, or not shown at all. A change
# applies at once to every copied date from today on, and to every date
# still to come. Reached from the event's pencil on your schedule
# (`from=schedule` goes back there) or from the Calendars page. Your own
# calendars only: anyone else's is a 404.
class CalendarSeriesController < ApplicationController
  include HouseholdScoped

  before_action :set_series

  def edit
    load_page
  end

  def update
    was_hidden = @series.hidden?
    if @series.update(series_params)
      if was_hidden && !@series.hidden?
        # Its dates were taken off: bring them back from the calendar.
        @series.calendar_feed.sync!
      else
        Household.batching_cards { @series.refresh_tasks! }
      end
      @locations = current_household.locations.to_a
      redirect_to back_path, notice: saved_notice, status: :see_other
    else
      load_page
      render :edit, status: :unprocessable_content
    end
  end

  private

  def set_series
    @series = CalendarSeries.joins(:calendar_feed).includes(:calendar_feed, :location)
                            .where(calendar_feeds: { household_id: current_household.id, user_id: current_user.id })
                            .find_by(id: params[:id]) or not_found
  end

  def load_page
    @dates = @series.upcoming_tasks.where("COALESCE(tasks.ends_at, tasks.starts_at) > ?", Time.current).order(:starts_at)
    @locations = current_household.locations.in_display_order
  end

  # "Where it puts me" is one menu: blank (the calendar's place), one of
  # the household's locations by id, or OTHER_PLACE with a place typed.
  def series_params
    attributes = params.require(:calendar_series).permit(:availability, :where, :place_other, :hidden)
    attributes[:availability] = attributes[:availability].presence if attributes.key?(:availability)
    if attributes.key?(:where)
      where = attributes.delete(:where)
      other = attributes.delete(:place_other)
      attributes[:location_id] = (where unless where.blank? || where == Task::OTHER_PLACE)
      attributes[:place] = (other if where == Task::OTHER_PLACE)
    end
    attributes
  end

  def back_path
    params[:from] == "schedule" ? tasks_path : calendar_feeds_path
  end

  def saved_notice
    every = @series.repeats? ? "every date of #{@series.title}" : @series.title
    if @series.hidden?
      "#{@series.title} won't show here any more."
    else
      label = ScheduleHelper::AVAILABILITY.fetch(@series.availability || @series.calendar_feed.availability).first
      spot = @series.place_label(@locations) if @series.location || @series.place
      "Saved: #{every} shows you as #{label}#{" at #{spot}" if spot}."
    end
  end
end
