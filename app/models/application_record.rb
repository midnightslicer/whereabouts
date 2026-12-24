class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  # Preloads `associations` on `records`, taking the records they point at
  # from `known` (what the page has loaded already: the household's places
  # and members) and querying only for the rest, such as an archived place.
  def self.preload_from(known, records, associations)
    ActiveRecord::Associations::Preloader.new(records: records.to_a, associations: associations, available_records: known.to_a).call
    records
  end
end
