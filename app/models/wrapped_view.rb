# Where someone is with one year's Wrapped (Wrapped) in one household:
# `closed_at`, they closed the popup (a banner on the home page takes over);
# `hidden_at`, they dismissed the banner too; `viewed_at`, they reached the
# last page, which is what opens other people's to them and theirs to others.
class WrappedView < ApplicationRecord
  STAMPS = %w[closed hidden viewed].freeze

  belongs_to :user
  belongs_to :household

  validates :year, presence: true # one each: the unique index

  # Stamps it the first time only, so when they first watched it stays put.
  def self.mark!(user, household, year, stamp)
    column = "#{STAMPS.find { |name| name == stamp.to_s } or raise ArgumentError, "unknown stamp"}_at"
    view = find_or_create_by!(user: user, household: household, year: year)
    view.update!(column => Time.current) if view[column].nil?
    view
  end

  def self.viewed?(user, household, year)
    where(user: user, household: household, year: year).where.not(viewed_at: nil).exists?
  end

  # What the home page shows for it: :popup, then :banner once that's
  # closed, then nothing once it's been watched or dismissed.
  def self.invitation(view)
    return :popup if view.nil?
    return if view.viewed_at || view.hidden_at

    view.closed_at ? :banner : :popup
  end
end
