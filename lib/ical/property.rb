module Ical
  # A content line: NAME;PARAM=value;PARAM="quoted:value":VALUE.
  Property = Data.define(:name, :params, :value)
end
