# What an agent changed through the API (Api::V1), for history: who the
# human was (the key's person, who gets the credit in notifications), which
# agent acted, and what it touched. Append-only, and the subject's name is
# kept as text so the history survives the subject being removed.
class CreateAgentActions < ActiveRecord::Migration[8.1]
  def change
    create_table :agent_actions do |t|
      t.references :household, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.references :api_key, foreign_key: true
      t.string :agent_name, null: false
      t.string :action, null: false
      t.string :subject_type
      t.integer :subject_id
      t.string :subject_label
      t.datetime :created_at, null: false
    end
    add_index :agent_actions, %i[household_id user_id created_at]
    add_index :agent_actions, %i[subject_type subject_id]
  end
end
