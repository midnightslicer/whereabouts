require "test_helper"

class PwaTest < ActionDispatch::IntegrationTest
  test "the manifest is served signed out, uncached, with what an install needs" do
    get pwa_manifest_path
    assert_response :success
    assert_equal "/manifest.webmanifest", pwa_manifest_path
    assert_equal "application/manifest+json", response.media_type
    assert_equal "no-store", response.headers["Cache-Control"] # varies with who asks

    manifest = JSON.parse(response.body)
    %w[id name short_name description start_url scope display theme_color background_color icons].each do |key|
      assert manifest[key].present?, "manifest is missing #{key}"
    end
    assert_equal "standalone", manifest["display"]
    assert_equal "/", manifest["scope"]
    assert manifest["start_url"].start_with?("/")
    assert_operator manifest["short_name"].length, :<=, PwaController::SHORT_NAME_MAX

    icons = manifest["icons"].index_by { |icon| [ icon["sizes"], icon["purpose"] ] }
    assert icons[[ "192x192", "any" ]]
    assert icons[[ "512x512", "any" ]]
    assert icons[[ "512x512", "maskable" ]]
    manifest["icons"].each { |icon| assert Rails.public_path.join(icon["src"].delete_prefix("/")).file?, "#{icon['src']} is missing" }
  end

  test "the manifest's colours, which Android paints the system bars in, follow your theme and dark mode" do
    get pwa_manifest_path
    assert_equal PwaController::THEME_COLORS[:light], JSON.parse(response.body)["theme_color"]

    cookies[:scheme] = "dark"
    get pwa_manifest_path
    manifest = JSON.parse(response.body)
    assert_equal PwaController::THEME_COLORS[:dark], manifest["theme_color"]
    assert_equal PwaController::BACKGROUND_COLORS[:dark], manifest["background_color"]

    user = users(:member)
    sign_in user
    get pwa_manifest_path
    theme = ColorTheme.for(user.color)
    manifest = JSON.parse(response.body)
    assert_equal theme.surface(:dark), manifest["theme_color"]
    assert_equal theme.dark["--bg"], manifest["background_color"]
  end

  test "the manifest names the board" do
    Setting.set("app_name", "The O'Brien family")
    get pwa_manifest_path
    manifest = JSON.parse(response.body)
    assert_equal "The O'Brien family", manifest["name"]
    assert_equal "The O'Brien", manifest["short_name"]
  end

  test "short names fit under an iPhone icon" do
    assert_equal "Home", PwaController.short_name("Home")
    assert_equal "OurOwnPlace", PwaController.short_name("Our Own Place")
    assert_equal "Grandma's", PwaController.short_name("Grandma's lake house board")
    assert_equal "The O'Briens", PwaController.short_name("The O'Briens")
    assert_equal "Supercalifra", PwaController.short_name("Supercalifragilistic")
  end

  test "the service worker is served signed out, uncached, as JavaScript, with a version" do
    get pwa_service_worker_path
    assert_response :success
    assert_equal "/service-worker.js", pwa_service_worker_path
    assert_equal "text/javascript", response.media_type
    assert_equal "no-cache", response.headers["Cache-Control"]
    assert_match(/const VERSION = "\h{12}"/, response.body)
    assert_includes response.body, "/offline.html"
  end

  test "the service worker keeps only the app's own scripts and stylesheets, never a page or a photo" do
    get pwa_service_worker_path
    pattern = Regexp.new(response.body[%r{const DIGESTED = /(.+)/$}, 1])
    %w[/assets/application-4b3bd749.css /assets/application-4b3bd749.js /assets/chunk-YX7F2HNK.digested.js].each { |path| assert_match pattern, path }
    [ "/", "/tasks", "/photos/abc--4b3bd749", "/assets/application.js", "/cable", "/manifest.webmanifest" ].each { |path| assert_no_match pattern, path }
  end

  test "pages fetch the scripts they need together, and only the wall loads the wall's stylesheet" do
    sign_in users(:admin)
    get root_path
    assert_select "link[rel=modulepreload][href*='/chunk-']"
    assert_select "link[rel=modulepreload][href*='/src-']", 1 # Action Cable
    assert_select "link[rel=modulepreload][href*='/wall-']", 0
    assert_select "link[rel=stylesheet][href*='kiosk']", 0
    get wall_path(households(:smiths).slug)
    assert_select "link[rel=modulepreload][href*='/wall-']", 1
    assert_select "link[rel=stylesheet][href*='kiosk']", 1
    get new_pet_location_path
    assert_select "link[rel=modulepreload][href*='/board-']", 1
    get new_pet_path
    assert_select "link[rel=modulepreload][href*='/photo-']", 1
  end

  test "both are served before setup, past the first-run gate" do
    Task.delete_all
    HouseholdMembership.delete_all
    Invitation.delete_all
    User.delete_all
    get pwa_manifest_path
    assert_response :success
    get pwa_service_worker_path
    assert_response :success
  end

  test "the offline page and every icon exist" do
    %w[offline.html icon.svg icon.png icon-192.png icon-512.png icon-maskable-512.png apple-touch-icon.png
       icon-wall.svg icon-wall-192.png icon-wall-512.png icon-wall-maskable-512.png apple-touch-icon-wall.png badge-96.png].each do |file|
      assert Rails.public_path.join(file).file?, "public/#{file} is missing"
    end
  end

  test "app pages link the manifest and set the theme colour" do
    get new_user_session_path
    assert_select "link[rel=manifest][href='/manifest.webmanifest']"
    assert_select "meta[name=theme-color]", 2
    assert_select "meta[name=viewport][content*='viewport-fit=cover']"
    assert_select "link[rel=apple-touch-icon][href='/apple-touch-icon.png']"
  end

  test "app pages follow the reader's text size; the wall, fitted to its screen, doesn't" do
    get new_user_session_path
    assert_select "meta[name=text-scale][content=scale]"

    sign_in users(:admin)
    get wall_path(households(:smiths).slug)
    assert_select "meta[name=text-scale]", 0
  end

  test "the wall links its own manifest, with its own icon and title" do
    smiths = households(:smiths)
    sign_in users(:admin)
    get wall_path(smiths.slug)
    assert_response :success
    assert_select "link[rel=manifest][href=?][crossorigin=use-credentials]", "/h/#{smiths.slug}/manifest.webmanifest"
    assert_select "link[rel=apple-touch-icon][href='/apple-touch-icon-wall.png']"
    assert_select "meta[name=apple-mobile-web-app-title][content=?]", "The Smiths"
    assert_select "meta[name=theme-color][content='#0d1117']"
    assert_select "meta[name=push-key]", 0
    assert_select "[data-controller=push-sync]", 0
  end

  test "the wall manifest installs that wall, full screen, scoped to it" do
    smiths = households(:smiths)
    sign_in users(:admin)
    get wall_manifest_path(smiths.slug)
    assert_response :success
    assert_equal "application/manifest+json", response.media_type
    assert_equal "no-store", response.headers["Cache-Control"]

    manifest = JSON.parse(response.body)
    assert_equal "/h/the-smiths", manifest["id"]
    assert_equal "/h/the-smiths", manifest["start_url"]
    assert_equal "/h/the-smiths", manifest["scope"]
    assert_equal "fullscreen", manifest["display"]
    assert_equal "The Smiths wall", manifest["name"]
    assert_equal "The Smiths", manifest["short_name"]
    assert_equal({ "192x192 any" => true, "512x512 any" => true, "512x512 maskable" => true },
                 manifest["icons"].to_h { |icon| [ "#{icon['sizes']} #{icon['purpose']}", true ] })
    manifest["icons"].each { |icon| assert Rails.public_path.join(icon["src"].delete_prefix("/")).file?, "#{icon['src']} is missing" }
  end

  test "signed out or not a member, the wall manifest names nothing but the app" do
    get wall_manifest_path(households(:smiths).slug)
    assert_response :success
    assert_equal "Whereabouts wall", JSON.parse(response.body)["name"]

    stranger = User.create!(email: "x@example.com", password: "password123", display_name: "X")
    sign_in stranger
    get wall_manifest_path(households(:smiths).slug)
    assert_equal "Whereabouts wall", JSON.parse(response.body)["name"]

    get wall_manifest_path("no-such-wall")
    assert_response :success, "unknown slugs look the same as everyone else's"
  end

  test "odd slugs are refused" do
    get "/h/Bad%20Slug/manifest.webmanifest"
    assert_response :not_found
  end
end
