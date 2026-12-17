require "test_helper"

# The markup every page shares (layouts/application and layouts/wall): its
# language, landmarks and skip link, the one live region, the confirm dialog,
# and flashes that aren't live regions themselves.
class PageShellTest < ActionDispatch::IntegrationTest
  setup do
    @member = users(:member)
    @smiths = households(:smiths)
  end

  test "a page has its language, a skip link to <main>, and a named nav" do
    sign_in @member
    get root_path
    assert_select "html[lang=en]"
    assert_select "head > meta[charset=utf-8]:first-child"
    assert_select "body > a.skip-link:first-child[href='#content']", text: "Skip to content"
    assert_select "main#content[tabindex='-1']"
    assert_select "nav.nav[aria-label=Main]"
  end

  test "one empty live region; the notification stack is a named region, not a live one" do
    sign_in @member
    get root_path
    assert_select "#announcer[aria-live=polite][data-turbo-permanent]", text: ""
    assert_select "[aria-live]", 1
    assert_select ".overlay-stack[role=region][aria-label=Notifications]"
    assert_select "#notifications:not([aria-live])"
  end

  test "flashes aren't live regions (the toast controller reads them out), and alerts don't time out" do
    sign_in @member
    task = Task.create!(household: @smiths, title: "Bins", created_by: @member, assigned_to: @member)
    post start_task_path(task)
    follow_redirect!
    assert_select ".flash-notice.toast:not([role])[data-toast-delay-value='4000']"

    theirs = Task.create!(household: @smiths, title: "Theirs", created_by: users(:admin), assigned_to: users(:admin))
    post complete_task_path(theirs), headers: { "Referer" => tasks_url }
    follow_redirect!
    assert_select ".flash-alert.toast:not([role])[data-toast-delay-value='0']"
    assert_select "[role=alert], [role=status]", 0
  end

  test "data-turbo-confirm asks in a named dialog with Cancel focused" do
    sign_in @member
    get root_path
    assert_select "dialog#confirm.confirm-dialog[closedby=any][data-turbo-permanent][aria-labelledby=confirm_title]" do
      assert_select "h1#confirm_title"
      assert_select "form[method=dialog] button[value=cancel][autofocus]", text: "Cancel"
      assert_select "form[method=dialog] button.btn-danger[value=confirm]"
    end
  end

  test "the What's new dialog light-dismisses and opens from an invoker command" do
    sign_in @member
    get account_root_path
    assert_select "dialog#changelog[closedby=any] > h1#changelog_title"
    assert_select "button[commandfor=changelog][command=show-modal][data-changelog-open]"
  end

  test "adding and editing an item have their own page titles" do
    sign_in @member
    get new_task_path
    assert_select "title", text: /\AAdd something · /
    task = Task.create!(household: @smiths, title: "Dentist", created_by: @member, assigned_to: @member)
    get edit_task_path(task)
    assert_select "title", text: /\AEdit Dentist · /
  end

  test "the wall has its language, a <main> and a heading with the household's name" do
    sign_in @member
    get wall_path(@smiths.slug)
    assert_select "html[lang=en]"
    assert_select "title", text: "Who's where · #{@smiths.name}"
    assert_select "main > h1.visually-hidden", text: @smiths.name
  end

  test "copy buttons have a status next to them for screen readers" do
    sign_in @member
    get account_root_path
    assert_select "[data-controller=clipboard] [data-clipboard-target=button] + [role=status][data-clipboard-target=status].visually-hidden"
  end

  test "photos carry their size; the pet's own page loads its photo first, not lazily" do
    rex = @smiths.pets.create!(name: "Rex")
    rex.photo.attach(io: file_fixture("avatar.png").open, filename: "rex.png")
    sign_in @member
    get pet_path(rex)
    assert_select ".profile-avatar img[loading=eager][width='256'][height='256']"
    get pets_path
    assert_select ".person-avatar img[loading=lazy][width='256']"
  end
end
