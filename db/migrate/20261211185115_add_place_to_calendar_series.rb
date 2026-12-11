# A synced event's place, typed by its owner ("Other…") when it isn't one
# of the household's locations and the calendar's own place won't do.
class AddPlaceToCalendarSeries < ActiveRecord::Migration[8.1]
  def change
    add_column :calendar_series, :place, :string
  end
end
