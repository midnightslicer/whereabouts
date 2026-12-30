class Wrapped
  # One person's Wrapped: what each page says about them, against the rest
  # of the household. Pages with nothing to say are left out.
  class Story
    Role = Data.define(:title, :emblem, :reason)
    # { metric => [title, the icon on its medal, what it's for] }
    ROLES = {
      todos: [ "The Closer", :check, "for getting things done" ],
      meals: [ "Head Chef", :chef_hat, "for feeding the pets" ],
      sightings: [ "Pet Detective", :search, "for tracking down the pets" ],
      events: [ "The Planner", :calendar, "for filling the calendar" ],
      checkins: [ "Town Crier", :megaphone, "for keeping everyone posted" ],
      places: [ "The Explorer", :compass, "for getting out and about" ],
      quiet: [ "Keeper of the Peace", :moon, "for guarding the quiet" ],
      agent_augmented: [ "Agent Augmented", :bot, "for getting the most done with an agent" ]
    }.freeze
    FAMILY_PAGES = %i[stamps cans awards].freeze
    PERSON_PAGES = %i[postcard receipt poster hanger ribbon].freeze
    # Contests on the ribbon page.
    EVENTS = { meals: "Pet feeding", sightings: "Pet spotting", todos: "To-dos", places: "Getting around" }.freeze

    attr_reader :wrapped, :person

    delegate :household, :year, to: :wrapped

    def initialize(wrapped, person)
      @wrapped, @person = wrapped, person
    end

    # The family's first, then this person's own, then everyone's awards.
    def pages
      [
        :cover, :stamps,
        (:cans if wrapped.household_meals.positive?),
        (:postcard if places.any?),
        (:receipt if wrapped.household_todos.positive?),
        (:poster if poster_pet),
        (:hanger if statuses.any?),
        :ribbon,
        (:awards if wrapped.members.many?),
        :mailboxes
      ].compact
    end

    def first_name = self.class.first_name(person)
    def self.first_name(user) = user.display_name.to_s.split.first.presence || "Someone"

    def count(metric) = wrapped.count(metric, person)
    def rank(metric) = wrapped.rank(metric, person)

    # Whoever leads a contest, or nil when nobody has started.
    def leader(metric)
      user, n = wrapped.board(metric).first
      [ user, n ] if n.to_i.positive?
    end

    # The top few, with this person always among them: [[user, count], ...].
    def standings(metric, limit)
      board = wrapped.board(metric).select { |user, n| n.positive? || user == person }
      top = board.first(limit)
      top.any? { |user, _| user == person } ? top : top.first(limit - 1) + board.select { |user, _| user == person }
    end

    # The person one place ahead (or, for the leader, one behind) and the gap.
    def rival(metric)
      mine = count(metric)
      others = wrapped.board(metric).reject { |user, _| user == person }
      ahead = others.select { |_, n| n > mine }.last
      user, n = ahead || others.first
      [ user, n - mine ] if user && n.positive?
    end

    def places = wrapped.places.fetch(person.id, [])

    # Top to-dos: [[title, times], ...].
    def chores(limit = 5)
      mine_from(wrapped.todos).map(&:second).tally.sort_by { |title, n| [ -n, title ] }.first(limit)
    end

    def todo_weekday
      mine_from(wrapped.todos).map { |row| row.last.in_time_zone(wrapped.zone).strftime("%A") }.tally.max_by(&:last)&.first
    end

    # The pet they fed most: [pet, meals].
    def best_customer = favorite(mine_from(wrapped.feedings).map(&:second))

    # The pet on their poster: the one they reported most, else the one the
    # household did. [pet, times, by them?]
    def poster_pet
      return @poster_pet if defined?(@poster_pet)

      mine = favorite(mine_from(wrapped.sightings).map(&:second))
      theirs = mine || family_pet
      @poster_pet = theirs && [ *theirs, mine.present? ]
    end

    # The pet the whole household reported most: [pet, times].
    def family_pet = favorite(wrapped.sightings.map(&:second))

    # Where that pet was most often seen, by anyone.
    def haunt_of(pet)
      id, = wrapped.sightings.select { |row| row.second == pet.id && row.third }.map(&:third).tally.max_by(&:last)
      wrapped.location_name(id)
    end

    # { "free" => 2, ... } for the signs they hung.
    def statuses
      @statuses ||= wrapped.statuses.filter_map { |(id, kind), n| [ kind, n ] if id == person.id }.to_h
    end

    def top_status = statuses.max_by { |kind, n| [ n, kind == "busy" ? 1 : 0 ] }&.first

    # Their award. It's theirs whatever place they came, so it says
    # what it's for, never how it was won (Wrapped#roles).
    def role
      metric = wrapped.roles[person.id]
      if metric then Role.new(*ROLES.fetch(metric))
      elsif poster_pet&.last then Role.new("#{poster_pet.first.name}'s Lookout", :paw, "for watching over #{poster_pet.first.name}")
      else Role.new("Rookie of the Year", :sparkles, "for just getting started")
      end
    end

    # [[contest, place, how many took part], ...] where they have a score.
    def results
      EVENTS.filter_map do |metric, name|
        [ name, rank(metric), wrapped.board(metric).count { |_, n| n.positive? } ] if count(metric).positive?
      end
    end

    private

    def mine_from(rows) = rows.select { |row| row.first == person.id }

    def favorite(pet_ids)
      id, n = pet_ids.tally.slice(*wrapped.pets.keys).max_by { |pet_id, times| [ times, -pet_id ] }
      [ wrapped.pets[id], n ] if id
    end
  end
end
