require "test_helper"

# Changing email is Hearth Auth's (hearth_auth/account/email, its
# controllers). This checks it works on Whereabouts' account page.
class EmailChangeTest < ActionDispatch::IntegrationTest
  setup do
    @member = users(:member)
    sign_in @member
  end

  test "without email set up, it changes straight away with your password" do
    get account_root_path
    assert_select "form[action='#{account_email_path}'] input[name='email_change[email]']"
    assert_select "#email", 1, "one email section, the gem's"

    patch account_email_path, params: { email_change: { email: "new@example.com", current_password: "wrong" } }
    assert_response :unprocessable_content
    assert_select "#email", text: /password/i
    assert_select "section.account-section h2", text: "Profile", count: 1
    assert_equal "member@example.com", @member.reload.email

    patch account_email_path, params: { email_change: { email: "new@example.com", current_password: "password" } }
    assert_redirected_to account_root_path
    assert_equal "new@example.com", @member.reload.email

    sign_out @member
    post user_session_path, params: { user: { email: "new@example.com", password: "password" } }
    assert_redirected_to root_path
  end

  test "an email someone else has is refused" do
    patch account_email_path, params: { email_change: { email: users(:admin).email, current_password: "password" } }
    assert_response :unprocessable_content
    assert_equal "member@example.com", @member.reload.email
  end

  test "with email set up, the new address confirms it from our own mail address" do
    Setting.set("smtp_host", "smtp.example.com")
    assert_enqueued_emails 1 do
      patch account_email_path, params: { email_change: { email: "new@example.com", current_password: "password" } }
    end
    assert_equal "member@example.com", @member.reload.email, "not until the link is opened"
    perform_enqueued_jobs
    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "new@example.com" ], mail.to
    assert_equal [ AppSettings.mail_from[/[^<\s]+@[^>\s]+/] ], mail.from

    post users_email_change_path, params: { token: @member.email_change_token("new@example.com") }
    assert_equal "new@example.com", @member.reload.email
  ensure
    Setting.set("smtp_host", nil)
  end

  test "Devise's emails (password reset) come from our address in our layout" do
    Setting.set("smtp_host", "smtp.example.com")
    sign_out @member
    perform_enqueued_jobs do
      post user_password_path, params: { user: { email: @member.email } }
    end
    mail = ActionMailer::Base.deliveries.last
    assert_equal [ @member.email ], mail.to
    assert_equal [ AppSettings.mail_from[/[^<\s]+@[^>\s]+/] ], mail.from
    assert_kind_of ApplicationMailer, mail.delivery_handler.new
  ensure
    Setting.set("smtp_host", nil)
  end

  test "sign-up says the email can be changed later" do
    sign_out @member
    invitation = Invitation.create!(household: households(:smiths), invited_by: users(:admin), email: "kid@example.com")
    get invitation_path(invitation.raw_token)
    assert_select "small", text: /change it on your account page/
    assert_select "input[name=sign_in_with][value=email]", 0, "no emailed-links choice without email"
  end

  test "with email set up, joining can choose emailed sign-in links only" do
    Setting.set("smtp_host", "smtp.example.com")
    sign_out @member
    invitation = Invitation.create!(household: households(:smiths), invited_by: users(:admin), email: "kid@example.com")
    get invitation_path(invitation.raw_token)
    assert_select "input[name=sign_in_with][value=email]"
  ensure
    Setting.set("smtp_host", nil)
  end
end
