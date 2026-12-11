module Ical
  # One VEVENT: its properties by name, with the values a schedule needs
  # read out. Times come back as ActiveSupport::TimeWithZone; an all-day
  # event's start is midnight on the calendar's clock (`all_day?` says so).
  class Event
    def initialize(properties, zone)
      @zone = zone
      @properties = properties.group_by(&:name)
    end

    def [](name)
      @properties[name]&.first
    end

    def uid
      self["UID"]&.value.to_s.strip.presence
    end

    def summary
      Ical.unescape(self["SUMMARY"]&.value).to_s.squish.presence
    end

    # Unescaped, line breaks kept (an address is often several lines).
    def location
      Ical.unescape(self["LOCATION"]&.value).to_s.strip.presence
    end

    def sequence
      self["SEQUENCE"]&.value.to_i
    end

    def cancelled?
      self["STATUS"]&.value.to_s.strip.casecmp?("CANCELLED")
    end

    # "Show as free" (TRANSP:TRANSPARENT).
    def transparent?
      self["TRANSP"]&.value.to_s.strip.casecmp?("TRANSPARENT")
    end

    # CLASS:PRIVATE or CONFIDENTIAL: the owner marked it not for sharing.
    def private?
      %w[PRIVATE CONFIDENTIAL].include?(self["CLASS"]&.value.to_s.strip.upcase)
    end

    def all_day?
      raw_time(self["DTSTART"]).is_a?(Date)
    end

    def starts_at
      at(raw_time(self["DTSTART"]))
    end

    # DTEND, else DTSTART + DURATION, else a day for an all-day event and
    # no time at all for a timed one (RFC 5545 3.6.1).
    def ends_at
      start = starts_at or return
      finish = at(raw_time(self["DTEND"]))
      finish ||= (seconds = Ical.read_duration(self["DURATION"]&.value)) && start + seconds
      finish ||= all_day? ? start + 1.day : start
      [ finish, start ].max
    end

    def rrule
      self["RRULE"]&.value.to_s.strip.delete_prefix("RRULE:").presence
    end

    # Which date of the series this one replaces (a moved or changed date).
    def recurrence_id
      at(raw_time(self["RECURRENCE-ID"]))
    end

    def exdates
      times("EXDATE")
    end

    def rdates
      times("RDATE")
    end

    private

    def raw_time(property)
      property && Ical.read_time(property.value, property.params["TZID"], @zone)
    end

    def at(time)
      time.is_a?(Date) ? time.in_time_zone(@zone) : time
    end

    # Comma-separated lists, on as many lines as the feed likes. PERIOD
    # values (start/end) aren't read: they come back nil and are dropped.
    def times(name)
      Array(@properties[name]).flat_map do |property|
        property.value.split(",").map { |value| at(Ical.read_time(value, property.params["TZID"], @zone)) }
      end.compact
    end
  end
end
