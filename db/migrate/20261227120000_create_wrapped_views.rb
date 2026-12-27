# Where each person is with each year's Wrapped (WrappedView).
class CreateWrappedViews < ActiveRecord::Migration[8.1]
  def change
    create_table :wrapped_views do |t|
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :household, null: false, foreign_key: { on_delete: :cascade }
      t.integer :year, null: false
      t.datetime :closed_at
      t.datetime :hidden_at
      t.datetime :viewed_at
      t.timestamps
      t.index [ :user_id, :household_id, :year ], unique: true
    end
  end
end
