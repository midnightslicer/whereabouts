# One key reaches one household, as one person on it (ApiKey), for their
# own AI agent to use the API (Api::V1). Only a digest of the key is kept;
# the key itself is shown once, when it's made.
class CreateApiKeys < ActiveRecord::Migration[8.1]
  def change
    create_table :api_keys do |t|
      t.references :household, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :name, null: false
      t.string :token_digest, null: false, index: { unique: true }
      t.string :last_four, null: false
      t.boolean :can_change, null: false, default: true
      t.datetime :last_used_at
      t.timestamps
    end
  end
end
