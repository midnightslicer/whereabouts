module Ical
  # Text -> Ical::Calendar. Lines are unfolded (a line starting with a space
  # or tab continues the one before), components tracked with BEGIN/END,
  # and only top-level VEVENTs kept (an event's VALARMs are skipped).
  class Parser
    MAX_EVENTS = 20_000

    def self.parse(text, default_zone: Time.zone)
      new(text, default_zone).parse
    end

    def initialize(text, default_zone)
      @text = text.to_s.dup.force_encoding(Encoding::UTF_8).scrub("")
      @default_zone = default_zone
    end

    def parse
      raise Error, "That isn't a calendar." unless @text.lstrip.start_with?("BEGIN:VCALENDAR")

      calendar = {}
      events = []
      stack = []
      event = nil
      lines.each do |line|
        property = self.class.property(line) or next
        case property.name
        when "BEGIN"
          stack << property.value.upcase
          event = [] if stack == %w[VCALENDAR VEVENT]
        when "END"
          if stack == %w[VCALENDAR VEVENT] && event
            events << event
            raise Error, "That calendar has too many events." if events.size > MAX_EVENTS
            event = nil
          end
          stack.pop
        else
          if stack == %w[VCALENDAR VEVENT]
            event << property
          elsif stack == %w[VCALENDAR]
            calendar[property.name] ||= property.value
          end
        end
      end

      zone = Ical.zone_named(calendar["X-WR-TIMEZONE"]) || @default_zone
      Calendar.new(name: Ical.unescape(calendar["X-WR-CALNAME"]).presence,
                   zone: zone,
                   events: events.map { |properties| Event.new(properties, zone) })
    end

    # NAME;KEY=value;KEY="quoted; value":VALUE. Parameter values may be
    # quoted, and quotes may hold ; : and , which don't end anything.
    def self.property(line)
      name_end = line.index(/[;:]/) or return
      name = line[0...name_end].upcase
      return if name.empty?

      params = {}
      position = name_end
      while line[position] == ";"
        key_end = line.index("=", position) or return
        key = line[(position + 1)...key_end].upcase
        position = key_end + 1
        values = []
        loop do
          if line[position] == '"'
            close = line.index('"', position + 1) or return
            values << line[(position + 1)...close]
            position = close + 1
          else
            stop = line.index(/[;:,]/, position) || line.length
            values << line[position...stop]
            position = stop
          end
          break unless line[position] == ","

          position += 1
        end
        params[key] = values.join(",")
      end
      return unless line[position] == ":"

      Property.new(name: name, params: params, value: line[(position + 1)..])
    end

    private

    def lines
      unfolded = []
      @text.each_line(chomp: true) do |raw|
        raw = raw.delete_suffix("\r")
        if raw.start_with?(" ", "\t") && unfolded.any?
          unfolded[-1] = unfolded.last + raw[1..]
        elsif !raw.empty?
          unfolded << raw
        end
      end
      unfolded
    end
  end
end
