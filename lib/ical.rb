# iCalendar (RFC 5545) feeds, read with the Ruby standard library and
# ActiveSupport's time zones, plus the rrule gem for repeat rules (the one
# part hard enough to be worth a dependency):
#
#   Ical::Parser       text -> Ical::Calendar: its name, zone and events
#   Ical::Event        one VEVENT's properties, its times read in their zones
#   Ical::Occurrences  every event's dates between two times: repeats
#                      expanded, skipped dates (EXDATE) dropped, moved ones
#                      (RECURRENCE-ID) in their new place, cancelled ones gone
#   Ical::Fetch        gets a feed over http(s), refusing private addresses
#
# Only what a family calendar needs: events (no to-dos or journals), and
# time zones by name (IANA, Rails or the common Windows ones) rather than
# from each feed's VTIMEZONE rules.
module Ical
  class Error < StandardError; end

  module_function

  # TEXT values: \n is a line break, and \, \; \\ stand for themselves.
  def unescape(text)
    text&.gsub(/\\([nN,;\\])/) { $1 == "n" || $1 == "N" ? "\n" : $1 }
  end

  # Outlook names zones the Windows way; these are the ones a family is
  # likely to meet. Anything unknown falls back to the calendar's zone.
  WINDOWS_ZONES = {
    "Eastern Standard Time" => "America/New_York", "Central Standard Time" => "America/Chicago",
    "Mountain Standard Time" => "America/Denver", "US Mountain Standard Time" => "America/Phoenix",
    "Pacific Standard Time" => "America/Los_Angeles", "Alaskan Standard Time" => "America/Anchorage",
    "Hawaiian Standard Time" => "Pacific/Honolulu", "Atlantic Standard Time" => "America/Halifax",
    "Newfoundland Standard Time" => "America/St_Johns", "GMT Standard Time" => "Europe/London",
    "Greenwich Standard Time" => "Atlantic/Reykjavik", "W. Europe Standard Time" => "Europe/Berlin",
    "Romance Standard Time" => "Europe/Paris", "Central Europe Standard Time" => "Europe/Budapest",
    "Central European Standard Time" => "Europe/Warsaw", "E. Europe Standard Time" => "Europe/Chisinau",
    "FLE Standard Time" => "Europe/Kiev", "India Standard Time" => "Asia/Kolkata",
    "China Standard Time" => "Asia/Shanghai", "Tokyo Standard Time" => "Asia/Tokyo",
    "AUS Eastern Standard Time" => "Australia/Sydney", "New Zealand Standard Time" => "Pacific/Auckland",
    "UTC" => "Etc/UTC"
  }.freeze

  # An ActiveSupport::TimeZone for a TZID: an IANA name, a Rails name, a
  # Windows name, or a path ending in one (/mozilla.org/.../America/Chicago).
  def zone_named(tzid)
    name = tzid.to_s.delete('"').strip
    return if name.empty?

    ActiveSupport::TimeZone[name] ||
      (WINDOWS_ZONES[name] && ActiveSupport::TimeZone[WINDOWS_ZONES[name]]) ||
      (name.include?("/") && ActiveSupport::TimeZone[name.split("/").last(2).join("/")]) ||
      nil
  end

  # A DATE (all day: a Date) or DATE-TIME: UTC if it ends in Z (kept in
  # UTC, so a repeat rule on it keeps its UTC clock time, as RFC 5545 says),
  # else on the clock of its TZID, else of `zone` (a "floating" time).
  def read_time(value, tzid, zone)
    case value.to_s.strip
    when /\A(\d{4})(\d{2})(\d{2})\z/
      Date.new($1.to_i, $2.to_i, $3.to_i)
    when /\A(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(Z?)\z/
      parts = [ $1, $2, $3, $4, $5, $6 ].map(&:to_i)
      if $7 == "Z"
        ActiveSupport::TimeZone["UTC"].local(*parts)
      else
        (zone_named(tzid) || zone).local(*parts)
      end
    end
  rescue ArgumentError, RangeError
    nil
  end

  # P1W, P1DT2H30M, PT45M (and a leading - or +), as seconds.
  def read_duration(value)
    match = /\A([+-])?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?\z/.match(value.to_s.strip) or return
    seconds = match[2].to_i * 604_800 + match[3].to_i * 86_400 + match[4].to_i * 3600 + match[5].to_i * 60 + match[6].to_i
    match[1] == "-" ? -seconds : seconds
  end
end
