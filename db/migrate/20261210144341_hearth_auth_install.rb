# Adds what Hearth Auth needs, skipping anything already there.
class HearthAuthInstall < ActiveRecord::Migration[8.1]
  def change
    unless table_exists?(:passkeys)
      create_table :passkeys do |t|
        t.references :user, null: false, foreign_key: true
        t.string :external_id, null: false
        t.binary :public_key, null: false
        t.integer :algorithm, null: false
        t.integer :sign_count, null: false, default: 0
        t.string :transports
        t.boolean :backed_up, null: false, default: false
        t.string :name, null: false
        t.datetime :last_used_at
        t.timestamps
      end
      add_index :passkeys, :external_id, unique: true
    end

    # Email sign-in links and codes, and links an admin hands over.
    unless table_exists?(:sign_in_links)
      create_table :sign_in_links do |t|
        t.references :user, null: false, foreign_key: true
        t.string :token_digest, null: false
        t.string :code_digest
        t.integer :code_attempts, null: false, default: 0
        t.datetime :expires_at, null: false
        t.timestamps
      end
      add_index :sign_in_links, :token_digest, unique: true
    end

    {
      # Devise (database_authenticatable, recoverable, rememberable)
      email: [ :string, { null: false, default: "" } ],
      encrypted_password: [ :string, { null: false, default: "" } ],
      reset_password_token: [ :string, {} ],
      reset_password_sent_at: [ :datetime, {} ],
      remember_created_at: [ :datetime, {} ],
      remember_token: [ :string, {} ],
      # Changing it signs the person out everywhere.
      session_token: [ :string, {} ],
      # Passkeys
      webauthn_id: [ :string, {} ],
      # Two-step verification
      otp_secret: [ :text, {} ],
      otp_enabled_at: [ :datetime, {} ],
      otp_last_used_step: [ :integer, {} ],
      otp_recovery_codes: [ :text, {} ]
    }.each do |column, (type, options)|
      add_column :users, column, type, **options unless column_exists?(:users, column)
    end

    add_index :users, :email, unique: true unless index_exists?(:users, :email)
    add_index :users, :reset_password_token, unique: true unless index_exists?(:users, :reset_password_token)
  end
end
