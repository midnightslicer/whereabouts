# The synced calendar event a person was reported off property for, so the
# report can be taken back when the event is over (or goes with it, if the
# calendar drops it).
class AddTaskToLocationReports < ActiveRecord::Migration[8.1]
  def change
    add_reference :location_reports, :task, foreign_key: { on_delete: :cascade }
  end
end
