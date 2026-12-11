# Calendar sync: someone's calendar (a secret .ics address) copied onto
# their schedule as events. A feed's events are grouped into series by UID,
# so a choice made on one date ("Church: do not disturb") holds for all of
# them, and each date is a task that remembers which series and date it is.
class CreateCalendarFeeds < ActiveRecord::Migration[8.1]
  def change
    create_table :calendar_feeds do |t|
      t.references :household, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :name
      # Encrypted; nil only after a restore onto a server that can't read it.
      t.text :url
      # How reachable you are during its events, unless a series says otherwise.
      t.string :availability, null: false, default: "text"
      # Everyone else sees only "Busy".
      t.boolean :private, null: false, default: false
      t.datetime :last_synced_at
      t.string :last_error
      # Something it read but couldn't fully follow (a repeat rule), to say on its page.
      t.string :warning
      t.timestamps
    end

    create_table :calendar_series do |t|
      t.references :calendar_feed, null: false, foreign_key: { on_delete: :cascade }
      t.string :uid, null: false
      # As the calendar has them (refreshed on every sync).
      t.string :title
      t.string :calendar_place
      t.boolean :calendar_free, null: false, default: false
      t.boolean :calendar_private, null: false, default: false
      t.boolean :repeats, null: false, default: false
      # Your choices for every date of it: how reachable (nil: the feed's),
      # where (nil: the calendar's place), or not shown at all.
      t.string :availability
      t.references :location, foreign_key: true
      t.boolean :hidden, null: false, default: false
      t.timestamps
      t.index [ :calendar_feed_id, :uid ], unique: true
    end

    add_reference :tasks, :calendar_series, foreign_key: { on_delete: :nullify }, index: false
    # Which date of the series (when it was first planned for, epoch seconds).
    add_column :tasks, :calendar_key, :integer
    add_index :tasks, [ :calendar_series_id, :calendar_key ], unique: true
  end
end
