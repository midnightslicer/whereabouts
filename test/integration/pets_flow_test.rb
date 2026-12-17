require "test_helper"
require "turbo/broadcastable/test_helper"

class PetsFlowTest < ActionDispatch::IntegrationTest
  include Turbo::Broadcastable::TestHelper

  setup do
    @member = users(:member)
    @admin = users(:admin)
    @smiths = households(:smiths)
    @house = @smiths.locations.create!(name: "House", kind: "house", created_by: @admin)
    @yard = @smiths.locations.create!(name: "Yard", kind: "yard", created_by: @admin)
    @rex = @smiths.pets.create!(name: "Rex", species: "Dog", meals_per_day: 2, home: @house,
                                feeding_notes: "One cup at 7am and 6pm", created_by: @admin)
    @tom = @smiths.pets.create!(name: "Tom", species: "Cat", meals_per_day: 1, created_by: @admin)
    sign_in @member
  end

  test "the pets page shows each card" do
    get pets_path
    assert_response :success
    assert_select ".pet-card", 2
    assert_select ".pet-card", text: /Not reported yet/
    assert_select ".pet-card .status-chip", text: /Not fed yet today/
  end

  test "the pets page and the dashboard group pets by type, untyped ones last" do
    biscuit = @smiths.pets.create!(name: "Biscuit", species: "Dog", created_by: @admin)
    @smiths.pets.create!(name: "Shelly", created_by: @admin)

    get pets_path
    assert_select ".pet-group-title", 3
    assert_select ".pet-group:nth-of-type(1) .pet-group-title", text: /Cats\s*1/
    assert_select ".pet-group:nth-of-type(2) .pet-group-title", text: /Dogs\s*2/
    assert_select ".pet-group:nth-of-type(2) ##{dom_id(biscuit, :pet_card)}"
    assert_select ".pet-group:nth-of-type(3) .pet-group-title", text: /\AOther\s/

    # Within a place on the board: Rex and Biscuit in the yard are just dogs.
    [ @rex, biscuit ].each { |pet| LocationReport.create!(household: @smiths, subject: pet, location: @yard, reported_by: @admin) }
    get root_path
    assert_select "##{dom_id(@yard, :board_place)} .pet-group", 1
    assert_select "##{dom_id(@yard, :board_place)} .pet-group-title", 0
    assert_select ".pet-group-title", text: /Cats/
  end

  test "with one type there are no type headings" do
    @tom.update!(species: "Dog")
    get pets_path
    assert_select ".pet-group", 1
    assert_select ".pet-group-title", 0
  end

  test "the feed screen groups pets by type, in compact tiles" do
    get new_feeding_path
    assert_response :success
    assert_select ".pick-group", 2
    assert_select ".pick-group-title", text: "Cats"
    assert_select ".pick-group-title", text: "Dogs"
    assert_select ".pick-grid.pick-grid-pets", 2
    assert_select ".picker-shortcuts", count: 0
  end

  test "the where board: a zone per place, three at a house, pets where they were last seen" do
    LocationReport.create!(household: @smiths, subject: @rex, location: @house, spot: "outside", penned: true, reported_by: @admin)
    get new_pet_location_path
    assert_response :success
    zone = ->(location, spot, penned) {
      "[data-move-board-target=zone][data-location-id='#{location.id}'][data-spot='#{spot}'][data-penned='#{penned}']"
    }
    assert_select zone.(@house, "inside", 0), text: /Inside/
    assert_select zone.(@house, "outside", 0), text: /Outside/
    assert_select "#{zone.(@house, "outside", 1)} ##{dom_id(@rex, :move)}"
    # A zone is a labelled group holding one real button, not a button
    # wrapped round the pets' buttons.
    assert_select "[data-move-board-target=zone][role=button]", count: 0
    inside = css_select(zone.(@house, "inside", 0)).first
    assert_equal "group", inside["role"]
    assert_equal [ "House", "Inside" ], inside["aria-labelledby"].split.map { |id| css_select("##{id}").first.text.strip }
    assert_select "#{zone.(@house, "inside", 0)} > button.move-zone-target[type=button][data-action='move-board#tapZone']" \
                  "[aria-label='Move here: House, Inside']"
    assert_select "section.move-place[aria-label]", count: 0 # the h2 names it
    assert_select zone.(@yard, "", 0), 1
    assert_select ".move-unplaced ##{dom_id(@tom, :move)}"
    assert_select ".move-unplaced [data-move-board-target=zone]", count: 0 # you can't un-report a pet
    assert_select "a.move-done[href='#{pets_path}'][data-action='move-board#done']", text: /Done/ # back, or Pets
  end

  test "a drop on the board posts the move and gets the flash back as a stream" do
    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id, @tom.id ], location_id: @house.id, spot: "outside", penned: "1" } },
                             as: :turbo_stream
    assert_response :success
    assert_equal Mime[:turbo_stream], response.media_type
    assert_match "Rex and Tom are at House (outside, penned up).", response.body
    assert @rex.status.report.penned?

    post pet_locations_path, params: { check_in: { location_id: @yard.id } }, as: :turbo_stream
    assert_response :unprocessable_content
    assert_match "Pick at least one pet", response.body
  end

  test "a note typed after a move goes onto that move, and shows on the cards" do
    get new_pet_location_path
    assert_select "[data-move-board-note-url-value=?]", pet_location_note_path
    assert_select ".move-note [data-move-board-target=noteButton][hidden]", text: /Save note/
    # A form, so Enter waits for an IME to finish; the controller posts it.
    assert_select "form.move-note[data-action='submit->move-board#saveNote']" do
      assert_select "input#move_comment[data-action='change->move-board#saveNote']"
      assert_select "button[type=submit][data-move-board-target=noteButton]"
    end

    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id ], off_property: "1" } }, as: :turbo_stream
    assert_no_difference -> { LocationReport.count } do
      post pet_location_note_path, params: { pet_ids: [ @rex.id ], comment: "At the vet" }, as: :turbo_stream
    end
    assert_match "Note saved for Rex.", response.body
    report = @rex.status.report
    assert report.off_property?
    assert_equal "At the vet", report.comment

    get root_path
    assert_select "##{dom_id(@rex, :pet_card)} .report-comment", text: /At the vet/
    get pets_path
    assert_select "##{dom_id(@rex, :pet_card)} .report-comment", text: /At the vet/
  end

  test "a note on someone else's (or an older) move reports the place again, with the note" do
    LocationReport.create!(household: @smiths, subject: @tom, location: @yard, reported_by: @admin)
    assert_difference -> { LocationReport.count }, 1 do
      post pet_location_note_path, params: { pet_ids: [ @tom.id ], comment: "Asleep in the sun" }, as: :turbo_stream
    end
    report = @tom.status.report
    assert_equal [ @yard, @member, "Asleep in the sun" ], [ report.location, report.reported_by, report.comment ]
    assert_nil LocationReport.where(subject: @tom).order(:id).first.comment, "the admin's report keeps no note"

    post pet_location_note_path, params: { pet_ids: [ @rex.id ], comment: "Hi" }, as: :turbo_stream
    assert_match "Move a pet first", response.body, "Rex has never been placed"
  end

  test "pets can be put off property from the bottom of the board" do
    get new_pet_location_path
    assert_select ".move-board > section.move-off [data-move-board-target=zone][data-off-property='1'][role=group]" \
                  " > button.move-zone-target[aria-label='Move here: Off property']"
    assert_select ".move-step [data-move-board-target=status]", text: /Tap the pets/

    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id ], off_property: "1", location_id: @yard.id, spot: "inside" } },
                             as: :turbo_stream
    assert_response :success
    assert_match "Rex is off property.", response.body
    report = @rex.status.report
    assert report.off_property?
    assert_nil report.spot

    get new_pet_location_path
    assert_select ".move-off ##{dom_id(@rex, :move)}"
    assert_select ".move-unplaced ##{dom_id(@rex, :move)}", count: 0
    get pets_path
    assert_select "##{dom_id(@rex, :pet_card)}", text: /Off property/
    get pet_path(@rex)
    assert_select ".history-item", text: /Off property/
  end

  test "seen on a pet's card says it's still there, keeping the place but not the old note" do
    get pets_path
    assert_select "##{dom_id(@rex, :pet_card)} form[action='#{seen_pet_path(@rex)}']", count: 0 # nowhere to be seen yet

    first = LocationReport.create!(household: @smiths, subject: @rex, location: @house, spot: "outside", penned: true,
                                   comment: "Gate's shut", reported_by: @admin, created_at: 5.hours.ago)
    get pets_path
    assert_select "##{dom_id(@rex, :pet_card)} form[action='#{seen_pet_path(@rex)}'] button", text: /Seen/

    assert_difference -> { LocationReport.count }, 1 do
      post seen_pet_path(@rex), headers: { "HTTP_REFERER" => root_url }
    end
    assert_redirected_to root_url
    assert_equal "Rex is still at House.", flash[:notice]
    report = @rex.status.report
    assert_not_equal first, report
    assert_equal [ @house, "outside", true, @member ], [ report.location, report.spot, report.penned, report.reported_by ]
    assert_nil report.comment

    @rex.update!(visitor: true)
    @rex.leave!
    assert_no_difference -> { LocationReport.count } do
      post seen_pet_path(@rex)
    end
  end

  test "pets that never move can leave the where board, and come back" do
    post pet_locations_visibility_path, params: { shown_ids: [ "", @tom.id ] }
    assert_redirected_to new_pet_location_path
    assert_not @rex.reload.on_where_page?
    assert @tom.reload.on_where_page?

    get new_pet_location_path
    assert_select ".move-pet", 1
    assert_select ".move-manage summary", text: /1 hidden/
    assert_select ".move-manage input[name='shown_ids[]'][value='#{@rex.id}']:not([checked])"
    get pets_path
    assert_select "##{dom_id(@rex, :pet_card)} a[href^='#{new_pet_location_path}']", count: 0

    patch pet_path(@rex), params: { pet: { name: "Rex", meals_per_day: 2, on_where_page: "1" } }
    assert @rex.reload.on_where_page?
  end

  test "the pet form picks where it sleeps from photo tiles" do
    @rex.update!(home: @house)
    get edit_pet_path(@rex)
    assert_select ".pick-tile input[name='pet[home_id]']", count: 4 # Not set, House, Yard, New house
    assert_select ".pick-tile input[name='pet[home_id]'][value='#{@house.id}'][checked]"
    assert_select "select#pet_home_id", count: 0

    patch pet_path(@rex), params: { pet: { name: "Rex", meals_per_day: 2, home_id: "" } }
    assert_nil @rex.reload.home
  end

  test "a pet can have a custom type that then joins the menu" do
    post pets_path, params: { pet: { name: "Alma", species: Pet::NEW_KIND, new_species: "Alpaca", meals_per_day: 1 } }
    assert_equal "Alpaca", Pet.find_by!(name: "Alma").species

    get new_pet_path
    assert_select "select[name='pet[species]'] option", text: "Alpaca"
    assert_select "select[name='pet[species]'] option", text: "New type…"
    get edit_pet_path(Pet.find_by!(name: "Alma"))
    assert_select "select[name='pet[species]'] option[selected]", text: "Alpaca"
  end

  test "anyone can add a pet with feeding notes" do
    post pets_path, params: { pet: { name: "Bella", species: "Horse", birthday: "2020-04-02", meals_per_day: 3,
                                     feeding_notes: "Hay morning and night", home_id: @house.id } }
    bella = Pet.find_by!(name: "Bella")
    assert_redirected_to pet_path(bella)
    assert_equal @member, bella.created_by
    follow_redirect!
    assert_select ".feeding-notes", text: /Hay morning and night/
    assert_select ".task-meta", text: /Sleeps at House/
  end

  test "report several pets at once with a comment" do
    get new_pet_location_path(pet_ids: [ @rex.id ])
    assert_select "##{dom_id(@rex, :move)}.is-selected[aria-pressed=true]"
    assert_select "##{dom_id(@tom, :move)}:not(.is-selected)"

    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id, @tom.id ], location_id: @yard.id, comment: "Gate shut" } }
    assert_redirected_to pets_path
    follow_redirect!
    assert_select ".flash-notice", text: /Rex and Tom are at Yard/
    assert_select ".pet-card .pet-where-name", text: "Yard", count: 2
    assert_select ".pet-card .report-comment", text: /Gate shut/
  end

  test "a report missing pets or a new place's name explains itself and keeps what was picked" do
    post pet_locations_path, params: { check_in: { location_id: @yard.id } }
    assert_response :unprocessable_content
    assert_select ".flash-alert", text: /Pick at least one pet/

    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id ], location_id: "new", new_location_name: "" } }
    assert_response :unprocessable_content
    assert_select ".flash-alert", text: /New location can't be blank/
    assert_select "##{dom_id(@rex, :move)}.is-selected"
  end

  test "feeding shows the notes and counts meals" do
    get new_feeding_path
    assert_select ".feeding-notes", text: /One cup at 7am/

    post feedings_path, params: { check_in: { pet_ids: [ @rex.id, @tom.id ] } }
    follow_redirect!
    assert_select ".flash-notice", text: /Fed Rex and Tom/
    assert_equal 1, @rex.feedings.count
    assert_equal :fed, @tom.status.fed_state
  end

  test "the last feeding's comment shows on the card, and goes with the next meal" do
    post feedings_path, params: { check_in: { pet_ids: [ @rex.id ], comment: "Only ate half" } }
    get pets_path
    assert_select "##{dom_id(@rex, :pet_card)} .report-comment", text: /Only ate half/
    assert_select "##{dom_id(@tom, :pet_card)} .report-comment", 0

    post feedings_path, params: { check_in: { pet_ids: [ @rex.id ] } }
    get pets_path
    assert_select "##{dom_id(@rex, :pet_card)} .report-comment", 0
  end

  test "the dashboard shows pets with where they are and whether they've eaten" do
    LocationReport.create!(household: @smiths, subject: @rex, location: @yard, reported_by: @admin)
    get root_path
    assert_select ".pet-card", 2
    # Under the Yard heading, so the card says how fresh that is, not where.
    assert_select "##{dom_id(@yard, :board_place)} ##{dom_id(@rex, :pet_card)} .pet-where small", text: /Seen/
    assert_select "##{dom_id(@rex, :pet_card)} .pet-where-name", count: 0
    assert_select ".pet-card button", text: "Fed"
    # Whole cards are tap targets: each card's one card-link.
    assert_select "##{dom_id(@rex, :pet_card)} a.card-link[href='#{pet_path(@rex)}']", 1
    assert_select ".person-card a.card-link", minimum: 1
  end

  test "pets are on the wall, read-only, with where they are and whether they've eaten" do
    LocationReport.create!(household: @smiths, subject: @rex, location: @yard, reported_by: @admin)
    Feeding.create!(household: @smiths, pet: @rex, fed_by: @admin)
    get wall_path(@smiths.slug)
    assert_response :success
    assert_select ".wall-pet", 2
    assert_select ".wall-pet", text: /Rex.*Fed 1 of 2/m
    assert_select ".wall-pet button, .wall-pet form", count: 0
  end

  test "at a house you can say inside or outside, and it shows" do
    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id ], location_id: @house.id, spot: "outside" } }
    follow_redirect!
    assert_select ".flash-notice", text: "Rex is at House (outside)."
    assert_select "##{dom_id(@rex, :pet_card)} .pet-where-name", text: "House"
    assert_select "##{dom_id(@rex, :pet_card)} .spot-chip.is-outside", text: "Outside"
  end

  test "outside at a house you can say a pet is penned up, and it shows" do
    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id ], location_id: @house.id, spot: "outside", penned: "1" } }
    follow_redirect!
    assert_select ".flash-notice", text: "Rex is at House (outside, penned up)."
    assert_select "##{dom_id(@rex, :pet_card)} .pet-where-name", text: "House"
    assert_select "##{dom_id(@rex, :pet_card)} .spot-chip.is-penned", text: "Penned up"

    # The dashboard groups it under House, so the card shows the chip instead.
    get root_path
    assert_select "##{dom_id(@house, :board_place)} ##{dom_id(@rex, :pet_card)} .spot-chip.is-penned", text: "Penned up"
  end

  test "inside, outside and penned up only count at a house, and penned up only outside" do
    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id ], location_id: @yard.id, spot: "inside", penned: "1" } }
    assert_nil @rex.status.report.spot
    assert_not @rex.status.report.penned?
    follow_redirect!
    assert_select ".flash-notice", text: "Rex is at #{@yard.name}."

    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id ], location_id: @house.id, spot: "inside", penned: "1" } }
    assert_not @rex.status.report.penned?
    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id ], location_id: @house.id, penned: "1" } }
    assert_not @rex.status.report.penned?
    follow_redirect!
    assert_select ".flash-notice", text: "Rex is at House."
  end

  test "a pet we sit can be not here: off the board, the wall and the pickers, and back with one tap" do
    # Only for pets we sit.
    get pet_path(@rex)
    assert_select "form[action='#{away_pet_path(@rex)}']", count: 0
    post away_pet_path(@rex)
    assert_redirected_to pet_path(@rex)
    assert_not @rex.reload.away?

    @rex.update!(visitor: true)
    get pet_path(@rex)
    assert_select "form[action='#{away_pet_path(@rex)}']", 1
    post away_pet_path(@rex)
    assert @rex.reload.away?

    get pets_path
    assert_select ".pet-card", 1
    assert_select ".away-list", text: /Rex/
    get root_path
    assert_select ".pet-card .person-name", text: "Rex", count: 0
    get new_feeding_path
    assert_select "input[name='check_in[pet_ids][]'][value='#{@rex.id}']", count: 0
    get new_pet_location_path
    assert_select "##{dom_id(@rex, :move)}", count: 0
    get wall_path(@smiths.slug)
    assert_select ".wall-pet", text: /Rex/, count: 0

    # Even posted directly, an away pet isn't fed or moved.
    post feedings_path, params: { check_in: { pet_ids: [ @rex.id ] } }
    assert_equal 0, @rex.feedings.count

    get pet_path(@rex)
    assert_select ".away-banner", text: /Rex isn't here right now/
    post back_pet_path(@rex)
    assert_not @rex.reload.away?
    get root_path
    assert_select ".pet-card .person-name", text: "Rex"
  end

  test "you can take back your own feeding but not someone else's" do
    mine = Feeding.create!(household: @smiths, pet: @rex, fed_by: @member)
    theirs = Feeding.create!(household: @smiths, pet: @rex, fed_by: @admin)
    delete feeding_path(theirs)
    assert_response :forbidden
    delete feeding_path(mine)
    assert_not Feeding.exists?(mine.id)
  end

  test "only whoever added a pet (or an admin) can remove it" do
    delete pet_path(@rex)
    assert_response :forbidden
    sign_in @admin
    delete pet_path(@rex)
    assert @rex.reload.archived?
  end

  test "removing a pet or a place archives it: gone from the app, history kept" do
    LocationReport.create!(household: @smiths, subject: @rex, location: @yard, reported_by: @admin)
    feeding = Feeding.create!(household: @smiths, pet: @rex, fed_by: @admin)
    sign_in @admin
    delete pet_path(@rex)
    delete location_path(@yard)

    get pets_path
    assert_select ".pet-card .person-name", text: "Rex", count: 0
    get pet_path(@rex)
    assert_response :not_found
    get locations_path
    assert_select ".place-card h2", text: "Yard", count: 0
    get new_pet_location_path
    assert_select ".pick-place .pick-name", text: "Yard", count: 0

    assert Feeding.exists?(feeding.id)
    report = LocationReport.where(subject: @rex).sole
    assert_equal "Yard", report.location.name, "the report still knows the place"

    # The name is free for a new place.
    post locations_path, params: { location: { name: "Yard", kind: "yard" } }
    assert_equal 2, Location.where(name: "Yard").count
  end

  test "another household's pets and locations are not found" do
    other = Household.create!(name: "Others")
    stray = other.pets.create!(name: "Stray")
    place = other.locations.create!(name: "Theirs")
    get pet_path(stray)
    assert_response :not_found
    get edit_location_path(place)
    assert_response :not_found
  end

  test "a new place can be added right in the report form; typing an existing one's name reuses it" do
    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id, @tom.id ], location_id: "new", new_location_name: " Pool " } }
    pool = @smiths.locations.find_by!(name: "Pool")
    assert_equal @member, pool.created_by
    assert_equal [ pool, pool ], [ @rex, @tom ].map { |pet| pet.status.report.location }

    post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id ], location_id: "new", new_location_name: "yard" } }
    assert_equal 3, @smiths.locations.count
    assert_equal @yard, @rex.status.report.location
  end

  test "a pet's house can be added in the pet form without leaving it" do
    post pets_path, params: { pet: { name: "Bella", meals_per_day: 2, home_id: "new", new_home_name: "Barn house" } }
    bella = Pet.find_by!(name: "Bella")
    assert_equal "Barn house", bella.home.name
    assert bella.home.house?
  end

  test "a pet's photo saves; one saved on crop stays on the edit page, saving the form goes to the pet" do
    post pets_path, params: { pet: { name: "Bella", meals_per_day: 2, home_id: "",
                                     photo: fixture_file_upload("avatar.png", "image/png") } }
    assert Pet.find_by!(name: "Bella").photo_saved?

    patch pet_path(@rex), params: { photo_autosave: "1", pet: { photo: fixture_file_upload("avatar.png", "image/png") } }
    assert_redirected_to edit_pet_path(@rex)
    assert @rex.reload.photo_saved?

    patch pet_path(@rex), params: { pet: { name: "Rex" } }
    assert_redirected_to pet_path(@rex)
  end

  test "following a pet notifies you when someone else feeds or moves it" do
    post pet_subscription_path(@rex)
    assert @rex.followed_by?(@member)

    sign_in @admin
    assert_turbo_stream_broadcasts [ @member, :notifications ], count: 1 do
      post feedings_path, params: { check_in: { pet_ids: [ @rex.id, @tom.id ], comment: "half a cup" } }
    end
    # Not for your own reports.
    sign_in @member
    assert_turbo_stream_broadcasts [ @member, :notifications ], count: 0 do
      post pet_locations_path, params: { check_in: { pet_ids: [ @rex.id ], location_id: @yard.id } }
    end

    delete pet_subscription_path(@rex)
    assert_not @rex.followed_by?(@member)
  end
end
