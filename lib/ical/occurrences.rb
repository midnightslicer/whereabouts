require "rrule"

module Ical
  # One date of an event. `key` is the date it was first planned for (epoch
  # seconds; 0 for a one-off, which has only the one): it stays put when
  # that date is moved (RECURRENCE-ID, or a one-off's new time), so it's
  # how a copy of it is found again. `event` is the VEVENT its details
  # come from (the moved one's, if it was moved); `repeats` says whether its
  # series has more than one date.
  Occurrence = Data.define(:uid, :key, :starts_at, :ends_at, :all_day, :event, :repeats)

  # Every event's dates that overlap from...to. Repeat rules are expanded
  # with the rrule gem; skipped dates (EXDATE) dropped; moved or changed
  # dates (RECURRENCE-ID, matched by UID) shown in their new place;
  # cancelled ones left out. A rule that can't be expanded (rrule raises, or
  # it repeats more often than daily) shows its first date only, and its UID
  # is in `unrepeatable`.
  class Occurrences
    # More often than daily isn't a family event, and expanding it from a
    # start years back would walk millions of steps.
    SUB_DAILY = %w[HOURLY MINUTELY SECONDLY].freeze
    PER_SERIES = 1_000

    attr_reader :unrepeatable

    def initialize(calendar)
      @calendar = calendar
      @unrepeatable = []
    end

    def between(from, to)
      @calendar.events.group_by { |event| event.uid || "#{event.summary}|#{event['DTSTART']&.value}" }
               .flat_map { |uid, events| series(uid, events, from, to) }
               .sort_by { |occurrence| [ occurrence.starts_at, occurrence.uid ] }
    end

    private

    def series(uid, events, from, to)
      overrides, masters = events.partition(&:recurrence_id)
      master = masters.max_by(&:sequence)
      # The newest version of each moved date.
      overrides = overrides.group_by { |event| event.recurrence_id.to_i }.transform_values { |list| list.max_by(&:sequence) }
      repeats = master.present? && (master.rrule.present? || master.rdates.any?) || overrides.any?
      found = []

      if master && !master.cancelled? && (start = master.starts_at)
        length = master.ends_at - start
        skip = master.exdates.map(&:to_i).to_set + overrides.keys
        dates(uid, master, start, from - length, to).each do |date|
          next if skip.include?(date.to_i)

          # A one-off has one date, wherever it's moved to: its key is 0, so
          # moving it in the calendar moves its copy rather than replacing it.
          key = repeats ? date.to_i : 0
          found << Occurrence.new(uid: uid, key: key, starts_at: date, ends_at: date + length,
                                  all_day: master.all_day?, event: master, repeats: repeats)
        end
      end

      overrides.each do |key, event|
        next if event.cancelled? || event.starts_at.nil?

        found << Occurrence.new(uid: uid, key: key, starts_at: event.starts_at, ends_at: event.ends_at,
                                all_day: event.all_day?, event: event, repeats: true)
      end

      found.select { |occurrence| occurrence.ends_at > from && occurrence.starts_at < to }
    end

    # The start, the rule's dates and any RDATEs, each once.
    def dates(uid, event, start, from, to)
      dates = [ start ] + event.rdates.select { |date| date >= from && date < to }
      if (rule = event.rrule)
        dates += expand(uid, rule, start, from, to)
      end
      dates.uniq(&:to_i)
    end

    def expand(uid, rule, start, from, to)
      if SUB_DAILY.include?(rule[/FREQ=(\w+)/i, 1].to_s.upcase)
        @unrepeatable << uid
        return []
      end

      RRule::Rule.new(rule, dtstart: start, tzid: start.time_zone.tzinfo.name).between(from, to, limit: PER_SERIES)
    rescue StandardError
      # Malformed or beyond what rrule understands: first date only.
      @unrepeatable << uid
      []
    end
  end
end
