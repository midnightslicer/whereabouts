require "test_helper"

# The API people's own agents use (Api::V1), with a key from the Agents page.
class ApiTest < ActionDispatch::IntegrationTest
  setup do
    @household = households(:smiths)
    @member = users(:member)
    @admin = users(:admin)
    @house = @household.locations.create!(name: "House", kind: "house", created_by: @admin)
    @yard = @household.locations.create!(name: "Yard", kind: "yard", created_by: @admin)
    @rex = @household.pets.create!(name: "Rex", species: "Dog", meals_per_day: 2, home: @house, created_by: @admin)
    @tom = @household.pets.create!(name: "Tom", species: "Cat", meals_per_day: 1, created_by: @admin)
    @key = @household.api_keys.create!(user: @member, name: "Hermes")
  end

  def auth(key = @key) = { "Authorization" => "Bearer #{key.token}" }

  def api_get(path, **params) = get(path, params: params, headers: auth)
  def api(method, path, body = {}, key: @key) = send(method, path, params: body, headers: auth(key), as: :json)
  def json = response.parsed_body

  # ----- Keys -----

  test "without a working key nothing is answered" do
    get api_v1_root_path
    assert_response :unauthorized
    assert_match "Bearer", response.headers["WWW-Authenticate"]
    assert_match "Agents page", json["error"]

    get api_v1_root_path, headers: { "Authorization" => "Bearer wa_#{'x' * 40}" }
    assert_response :unauthorized
    get api_v1_root_path, headers: { "Authorization" => "Bearer #{@key.token_digest}" } # the digest isn't the key
    assert_response :unauthorized
  end

  test "the overview says which household, who the key acts as, and the ids to use" do
    api_get api_v1_root_path
    assert_response :success
    assert_equal "The Smiths", json.dig("household", "name")
    assert_equal Date.current.iso8601, json.dig("household", "today")
    assert_equal({ "name" => "Hermes", "can_change" => true, "acts_as" => "Member User" }, json["key"])
    assert_equal({ "version" => AgentSkill.version, "url" => "http://www.example.com/api/v1/skill" }, json["skill"])
    assert_equal AgentSkill.version, response.headers["X-Skill-Version"]
    assert_equal [ "House", "Yard" ], json["locations"].map { _1["name"] }
    assert_equal [ "Rex", "Tom" ], json["pets"].map { _1["name"] }
    assert_not_nil @key.reload.last_used_at
  end

  test "a key stops working when its person leaves the household" do
    household_memberships(:member_smiths).destroy!
    get api_v1_root_path, headers: auth
    assert_response :unauthorized
    assert_not ApiKey.exists?(@key.id), "leaving takes the keys with it"
  end

  test "a read-only key reads but changes nothing" do
    reader = @household.api_keys.create!(user: @member, name: "Reader", can_change: false)
    api_get api_v1_pets_path, key: reader
    assert_response :success

    api :post, api_v1_reports_path, { pet_ids: [ @rex.id ], location_id: @house.id }, key: reader
    assert_response :forbidden
    assert_match "only read", json["error"]
    api :post, api_v1_tasks_path, { title: "Nope" }, key: reader
    assert_response :forbidden
    assert_equal 0, LocationReport.count
  end

  test "an unknown route and unreadable JSON get JSON errors" do
    api_get "/api/v1/nope"
    assert_response :not_found
    assert_match "no GET /api/v1/nope", json["error"]

    post api_v1_reports_path, params: "{not json", headers: auth.merge("Content-Type" => "application/json")
    assert_response :bad_request
  end

  test "an agent fetches the skill with its key, read-only too" do
    reader = @household.api_keys.create!(user: @member, name: "Reader", can_change: false)
    get api_v1_skill_path, headers: auth(reader)
    assert_response :success
    assert_equal "whereabouts", json["name"]
    assert_equal AgentSkill.version, json["version"]
    assert_match(/my dog is home/i, json["files"]["SKILL.md"])
    assert_match "POST /reports", json["files"]["reference/api.md"]
    assert_no_match(/wa_[A-Za-z0-9]{40}/, json["files"].values.join)
  end

  # ----- Pets, places, reports, feedings -----

  test "reporting where a pet is, in a batch and one at a time" do
    api :post, api_v1_reports_path, { pet_ids: [ @rex.id, @tom.id ], location_id: @house.id, spot: "inside", comment: "Home at last" }
    assert_response :ok
    assert_equal "Rex and Tom are at House (inside).", json["message"]
    assert_equal [ @house.id, @house.id ], json["reports"].map { _1["location_id"] }

    api_get api_v1_pets_path
    assert_equal "House", json["pets"].find { _1["id"] == @rex.id }["where"]["location"]

    api :post, reports_api_v1_pet_path(@rex), { off_property: true, comment: "At the vet" }
    assert_response :ok
    assert json["report"]["off_property"]

    api :post, reports_api_v1_pet_path(@rex), { location_id: @yard.id }
    assert_response :ok
    assert_equal @yard.id, json["report"]["location_id"]
  end

  test "feeding a pet, then taking the meal back" do
    api :post, api_v1_feedings_path, { pet_ids: [ @rex.id, @tom.id ] }
    assert_response :created
    assert_equal "Fed Rex and Tom.", json["message"]
    assert_equal 2, Feeding.count

    api_get api_v1_pet_path(@rex)
    assert_equal 1, json["fed_today"]
    assert_equal "partly", json["fed_state"]

    api :delete, api_v1_feeding_path(Feeding.order(:id).first)
    assert_response :ok
    assert_equal 1, Feeding.count
  end

  test "pets and places can be added, edited and removed (archived)" do
    api :post, api_v1_pets_path, { name: "Biscuit", species: "Dog", meals_per_day: 2, home_id: @house.id }
    assert_response :created
    biscuit = json["pet"]
    assert_equal "Biscuit", biscuit["name"]
    assert_equal @house.id, biscuit["home_id"]

    api :patch, api_v1_pet_path(biscuit["id"]), { name: "Biscuit II" }
    assert_response :ok
    assert_equal "Biscuit II", json["pet"]["name"]

    api :post, api_v1_locations_path, { name: "Pasture", kind: "pasture" }
    assert_response :created
    pasture = json["location"]
    api :patch, api_v1_location_path(pasture["id"]), { name: "Big pasture" }
    assert_response :ok

    # Only who added it (or an admin) removes; the key acts as the member.
    api :delete, api_v1_pet_path(@rex.id)
    assert_response :forbidden
    api :delete, api_v1_pet_path(biscuit["id"])
    assert_response :ok
    assert_not @household.pets.exists?(id: biscuit["id"])
    assert @household.all_pets.exists?(id: biscuit["id"]), "archived, not deleted"
  end

  test "another household's pet, place and task are 404s" do
    other = Household.create!(name: "The Joneses")
    HouseholdMembership.create!(user: @admin, household: other)
    other_pet = other.pets.create!(name: "Jones Dog", species: "Dog", created_by: @admin)
    other_place = other.locations.create!(name: "Jones House", kind: "house", created_by: @admin)

    api_get api_v1_pet_path(other_pet)
    assert_response :not_found
    api_get api_v1_location_path(other_place)
    assert_response :not_found
    api :post, reports_api_v1_pet_path(other_pet), { location_id: @house.id }
    assert_response :not_found
    api :post, api_v1_reports_path, { pet_ids: [ other_pet.id ], location_id: @house.id }
    assert_response :unprocessable_content # ids outside the household are ignored, not leaked
    assert_equal 0, LocationReport.count
  end

  # ----- People -----

  test "the key's person can report themselves and set their status, never someone else" do
    api :post, me_location_api_v1_people_path, { location_id: @yard.id, comment: "Outside" }
    assert_response :ok
    assert_equal @yard.id, json["report"]["location_id"]
    assert_equal @member.id, json["report"]["subject_id"]

    api :post, me_location_api_v1_people_path, { off_property: true }
    assert_response :ok
    assert json["report"]["off_property"]

    api :post, me_status_api_v1_people_path, { availability: "busy" }
    assert_response :ok
    api :post, me_status_api_v1_people_path, { availability: "clear" }
    assert_response :ok
    assert StatusUpdate.where(user: @member, expires_at: ..Time.current).exists?
  end

  test "one person's day lists their items" do
    Task.create!(household: @household, title: "Water the plants", assigned_to: @member)
    api_get api_v1_person_path(@member.id)
    assert_response :success
    assert_equal [ "Water the plants" ], json["todos"].map { _1["title"] }
    assert_equal "Member User", json["person"]["name"]

    api_get api_v1_person_path(999_999)
    assert_response :not_found
  end

  # ----- Tasks -----

  test "adding, doing and removing a to-do" do
    api :post, api_v1_tasks_path, { title: "Water the plants", due_on: Date.current.iso8601 }
    assert_response :created
    task = json["task"]
    assert_equal "planned", task["status"]
    assert_equal [ @member.id ], task["people"].map { _1["id"] }

    api :post, start_api_v1_task_path(task["id"])
    assert_response :ok
    assert_equal "in_progress", json["task"]["status"]

    api :post, complete_api_v1_task_path(task["id"])
    assert_response :ok
    assert_equal "completed", json["task"]["status"]

    api :post, reopen_api_v1_task_path(task["id"])
    assert_response :ok
    assert_equal "planned", json["task"]["status"]

    api :patch, api_v1_task_path(task["id"]), { title: "Water the plants twice" }
    assert_response :ok
    assert_equal "Water the plants twice", json["task"]["title"]

    api :delete, api_v1_task_path(task["id"])
    assert_response :ok
    assert_not Task.exists?(task["id"])
  end

  test "an event links a place by name and only its people can finish it" do
    api :post, api_v1_tasks_path, { title: "Dentist", starts_at: (Time.current + 2.hours).iso8601,
                                    ends_at: (Time.current + 3.hours).iso8601, place: "Yard",
                                    person_ids: [ @admin.id ] }
    assert_response :created
    task = json["task"]
    assert_equal @yard.id, task["location_id"]

    # The key acts as the member: finishing the admin's item is refused.
    api :post, complete_api_v1_task_path(task["id"])
    assert_response :forbidden

    api_get api_v1_tasks_path
    assert_includes json["tasks"].map { _1["id"] }, task["id"]
  end

  test "a private to-do of someone else is invisible; their private event reads Busy" do
    Task.create!(household: @household, title: "Secret", private: true, created_by: @admin, assigned_to: @admin)
    Task.create!(household: @household, title: "Secret event", private: true, created_by: @admin, assigned_to: @admin,
                 starts_at: Time.current + 1.hour, ends_at: Time.current + 2.hours)

    api_get api_v1_tasks_path
    assert_equal [ "Busy" ], json["tasks"].map { _1["title"] }
  end

  test "agent changes are logged under the human, with the agent's name" do
    api :post, api_v1_reports_path, { pet_ids: [ @rex.id ], location_id: @house.id }
    assert_response :ok
    action = AgentAction.sole
    assert_equal [ @member, "Hermes", "Reported where", "Rex" ],
                 [ action.user, action.agent_name, action.action, action.subject_label ]
    assert_equal "LocationReport", action.subject_type
    assert_equal LocationReport.latest_for(@household, "Pet", [ @rex.id ])[@rex.id].id, action.subject_id

    api :post, api_v1_tasks_path, { title: "Water the plants" }
    assert_response :created
    assert_equal "Created", AgentAction.where(subject_type: "Task").sole.action

    # A read-only key's failed write logs nothing.
    reader = @household.api_keys.create!(user: @member, name: "Reader", can_change: false)
    before = AgentAction.count
    api :post, api_v1_feedings_path, { pet_ids: [ @rex.id ] }, key: reader
    assert_response :forbidden
    assert_equal before, AgentAction.count
  end

  test "pet history and the task page say who did it, and via which agent" do
    api :post, api_v1_reports_path, { pet_ids: [ @rex.id ], location_id: @house.id }
    api :post, api_v1_tasks_path, { title: "Water the plants" }
    task = Task.find_by!(title: "Water the plants")
    api :post, start_api_v1_task_path(task)

    sign_in @member
    get pet_path(@rex)
    assert_response :success
    assert_select ".history-item", text: /Member User via Hermes/

    get task_path(task)
    assert_response :success
    assert_select "h2", /Changed by an agent/
    assert_select ".item-card", text: /Started via Hermes.*Member User/m
  end

  test "days off: own only unless admin" do
    api :post, "/api/v1/days_off", { starts_on: Date.current.iso8601, ends_on: Date.current.iso8601 }
    assert_response :created

    api :post, "/api/v1/days_off", { user_id: @admin.id, starts_on: Date.current.iso8601 }
    assert_response :not_found
  end
end
