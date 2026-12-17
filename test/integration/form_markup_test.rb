require "test_helper"

# What the forms tell browsers and screen readers: invalid fields, linked
# hints, and how identifier fields are typed.
class FormMarkupTest < ActionDispatch::IntegrationTest
  setup do
    @member = users(:member)
    @admin = users(:admin)
    @smiths = households(:smiths)
  end

  test "a failed save marks the field itself invalid, not a wrapper, and leaves its label alone" do
    sign_in @member
    post tasks_path, params: { task: { title: "" } }
    assert_response :unprocessable_content
    assert_select "input#task_title[aria-invalid=true]", 1
    assert_select "label[for=task_title]:not([aria-invalid])", 1
    assert_select ".field_with_errors", 0
  end

  test "the task form links its hints and the checked availability's wording" do
    sign_in @member
    get new_task_path
    assert_select ".who-chips[aria-labelledby=task_assignee_ids_label][aria-describedby=task_assignee_ids_hint]"
    assert_select "small#task_assignee_ids_hint"
    assert_select "input#task_on_date[aria-describedby=task_on_date_hint]"
    assert_select "small#task_on_date_hint"
    assert_select "select#task_place_choice[aria-describedby=task_place_choice_hint]"
    assert_select ".avail-options[role=radiogroup][aria-labelledby=task_availability_label]:not([aria-label])"
    ScheduleHelper::AVAILABILITY_HINTS.each do |value, hint|
      assert_select "input#task_availability_#{value}[aria-describedby=task_availability_#{value}_hint]"
      assert_select "span#task_availability_#{value}_hint", text: "#{hint}."
    end
    assert_select "input#task_private[aria-describedby=task_private_hint]"
  end

  test "radio chips in a fieldset have no extra radiogroup, and each calendar's hint ids are its own" do
    sign_in @member
    get edit_work_schedule_path
    assert_select "fieldset .avail-options[role=radiogroup]", 0
    assert_select "input[name='work_schedule[availability]'][value=text][aria-describedby=work_schedule_availability_text_hint]"
    assert_select "span#work_schedule_availability_text_hint"

    get calendar_feeds_path
    assert_select "span#calendar_feed_availability_busy_hint", 1
    assert_select "input[name='calendar_feed[url]'][autocapitalize=none][autocorrect=off][spellcheck=false]"
  end

  test "admin identifier fields aren't capitalised or corrected, and the SMTP password isn't offered to a manager" do
    sign_in @admin
    get admin_settings_path
    %w[smtp_host smtp_user smtp_from].each do |field|
      assert_select "input#settings_#{field}[autocapitalize=none][autocorrect=off][spellcheck=false]"
    end
    assert_select "input#settings_smtp_port[inputmode=numeric]"
    assert_select "input#settings_smtp_password[autocomplete=off]"

    get edit_admin_household_path(@smiths)
    assert_select "input#household_slug[autocapitalize=none][spellcheck=false]"

    get new_admin_invitation_path
    assert_select "input#invitation_email[autocomplete=off][aria-describedby=invitation_email_hint]"
  end

  test "someone else's profile isn't autofilled with the admin's own name and birthday" do
    sign_in @admin
    get edit_person_profile_path(@member)
    assert_select "input#user_display_name[autocomplete=off]"
    assert_select "input#user_birthday[autocomplete=off]"

    get account_root_path
    assert_select "input#user_display_name[autocomplete=name]"
    assert_select "input#user_birthday[autocomplete=bday][aria-describedby=user_birthday_hint]"
  end
end
