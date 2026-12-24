class Setting < ApplicationRecord
  encrypts :value, deterministic: false

  validates :key, presence: true, uniqueness: true

  # Reads a setting by key, returning nil when absent. All rows are loaded
  # once per request (there are only a handful), since the layout, mailers
  # and AppSettings each ask for several keys; each is decrypted only when
  # it's asked for.
  def self.get(key)
    all_by_key[key.to_s]&.readable_value
  end

  # Writes a setting by key, creating or updating the row.
  def self.set(key, value)
    where(key: key.to_s).first_or_initialize.update!(value: value)
    Current.settings = nil
  end

  def self.all_by_key
    Current.settings ||= all.index_by(&:key)
  rescue ActiveRecord::StatementInvalid, ActiveRecord::NoDatabaseError, ActiveRecord::ConnectionNotEstablished
    {} # no database or table yet (first boot, asset precompile)
  end

  # A value encrypted under different keys (a restored backup without its
  # master key, say) reads as blank instead of taking every page down.
  # Worked out once: these rows last the request (Setting.all_by_key).
  def readable_value
    return @readable_value if defined?(@readable_value)

    @readable_value = value
  rescue ActiveRecord::Encryption::Errors::Base => error
    Rails.logger.warn("Setting #{key} could not be decrypted (#{error.class}); treating it as blank")
    @readable_value = nil
  end
end
