class AddCalendarSyncSkippedAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :calendar_sync_skipped_at, :datetime
  end
end
