module Ical
  # What a feed holds: its name (X-WR-CALNAME), its zone (X-WR-TIMEZONE,
  # for times that don't name one) and its events (Ical::Event).
  Calendar = Data.define(:name, :zone, :events)
end
