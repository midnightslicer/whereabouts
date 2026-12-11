# Your calendars, synced onto your schedule: add one by its secret address
# (synced at once, and only kept if that works), choose how its events show
# you by default, sync it now, or remove it. Always your own, in the
# current household: anyone else's is a 404. The address is never shown
# back, only its host.
class CalendarFeedsController < ApplicationController
  include HouseholdScoped

  before_action :set_feed, only: [ :update, :destroy, :sync ]

  def index
    @feed = CalendarFeed.new(availability: "text")
    load_page
  end

  def create
    @feed = current_household.calendar_feeds.new(feed_params.merge(user: current_user))
    if @feed.save && first_sync(@feed)
      redirect_to calendar_feeds_path, notice: synced_notice(@feed), status: :see_other
    else
      # It couldn't be read: nothing is kept, and the form says why.
      error = @feed.persisted? && @feed.reload.last_error
      @feed.destroy if @feed.persisted?
      @feed = CalendarFeed.new(feed_params.except(:url))
      @feed.errors.add(:base, error) if error
      @feed.validate unless error
      load_page
      render :index, status: :unprocessable_content
    end
  end

  # Its name, how its events show you and whether they're private, or a
  # fresh address (after it was reset, or lost in a restore).
  def update
    attributes = feed_params
    attributes = attributes.except(:url) if attributes[:url].blank?
    if @feed.update(attributes)
      if @feed.saved_change_to_url?
        @feed.sync! ? redirect_to(calendar_feeds_path, notice: synced_notice(@feed), status: :see_other) :
                      redirect_to(calendar_feeds_path, alert: @feed.last_error, status: :see_other)
      else
        @feed.refresh_tasks!
        redirect_to calendar_feeds_path, notice: "Saved #{@feed.label}.", status: :see_other
      end
    else
      redirect_to calendar_feeds_path, alert: @feed.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def sync
    if @feed.sync!
      redirect_back_or_to calendar_feeds_path, notice: synced_notice(@feed), status: :see_other, allow_other_host: false
    else
      redirect_back_or_to calendar_feeds_path, alert: @feed.last_error, status: :see_other, allow_other_host: false
    end
  end

  def destroy
    Household.batching_cards { @feed.destroy }
    redirect_to calendar_feeds_path, notice: "Removed #{@feed.label}: its events are off your schedule.", status: :see_other
  end

  private

  # A calendar is only kept if its first sync works: one that fails in a
  # way nobody planned for (not just a bad link) is taken away again too.
  def first_sync(feed)
    feed.sync!
  rescue StandardError
    feed.destroy
    raise
  end

  def set_feed
    @feed = CalendarFeed.for_person(current_household, current_user).find_by(id: params[:id]) or not_found
  end

  # Your calendars, their events (repeating ones first) and each one's
  # next date and how many are coming up.
  def load_page
    @feeds = CalendarFeed.for_person(current_household, current_user).includes(series: :location).to_a
    upcoming = Task.where(calendar_series_id: @feeds.flat_map { |feed| feed.series.map(&:id) })
                   .where("COALESCE(tasks.ends_at, tasks.starts_at) > ?", Time.current).group(:calendar_series_id)
    @next_dates = upcoming.minimum(:starts_at)
    @date_counts = upcoming.count
    @locations = current_household.locations.in_display_order
  end

  def synced_notice(feed)
    count = feed.upcoming_tasks.count
    "Synced #{feed.label}: #{count.zero? ? 'nothing coming up' : "#{helpers.pluralize(count, 'event')} on your schedule"}."
  end

  def feed_params
    params.require(:calendar_feed).permit(:url, :name, :availability, :private)
  end
end
