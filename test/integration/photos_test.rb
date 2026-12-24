require "test_helper"

# Photos of people, pets and places (PhotosController): the browser keeps
# them, nobody in between does, and they need a signed-in person.
class PhotosTest < ActionDispatch::IntegrationTest
  setup do
    @member = users(:member)
    @member.avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png", content_type: "image/png")
    sign_in @member
    get root_path
    @path = css_select("#{card(@member)} .person-avatar img").first["src"]
  end

  test "a photo comes in one request, for the browser to keep and nobody else" do
    get @path
    assert_response :success
    assert_equal "image/png", response.media_type
    assert_equal file_fixture("avatar.png").binread, response.body.b
    control = response.headers["Cache-Control"]
    assert_match(/private/, control)
    assert_match(/immutable/, control)
    assert_operator control[/max-age=(\d+)/, 1].to_i, :>=, 1.year.to_i
    assert_no_match(/public/, control)

    get @path, headers: { "If-None-Match" => response.headers["ETag"] }
    assert_response :not_modified
  end

  test "a new photo has a new address" do
    @member.avatar.attach(io: StringIO.new(file_fixture("avatar.png").binread + "x"), filename: "avatar.png", content_type: "image/png")
    get root_path
    assert_not_equal @path, css_select("#{card(@member)} .person-avatar img").first["src"]
  end

  test "signed out there's no photo, and nothing keeps the answer" do
    sign_out @member
    get @path
    assert_not response.successful?
    assert_no_match(/public|max-age=[1-9]/, response.headers["Cache-Control"].to_s)
  end

  test "a made-up address, a missing file and Rails's public proxy all answer 404" do
    get photo_path("nonsense")
    assert_response :not_found

    get rails_storage_proxy_path(@member.avatar)
    assert_response :not_found

    blob = @member.avatar.blob
    blob.service.delete(blob.key)
    get @path
    assert_response :not_found
    assert_equal "no-store", response.headers["Cache-Control"]
  end
end
