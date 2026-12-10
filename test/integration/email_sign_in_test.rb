require "test_helper"

# Hearth Auth's "Email me a sign-in link" and password reset, through
# Whereabouts' own filters and settings. The gem tests the flows; these
# check the rules that have to hold here: forms anyone can reach never email
# an address without an account, and a link doesn't skip two-step
# verification.
class EmailSignInTest < ActionDispatch::IntegrationTest
  setup do
    @member = users(:member)
    Setting.set("smtp_host", "smtp.example.com")
  end

  teardown do
    Setting.set("smtp_host", nil)
  end

  test "the sign-in page offers an emailed link only while email is set up" do
    get new_user_session_path
    assert_select "a[href='#{new_user_email_sign_in_path}']"
    assert_select ".devise-links", text: /whoever runs this board/

    Setting.set("smtp_host", nil)
    get new_user_session_path
    assert_select "a[href='#{new_user_email_sign_in_path}']", count: 0
  end

  test "a sign-in link is emailed to an account, and to nobody else" do
    assert_no_enqueued_emails do
      post user_email_sign_in_path, params: { user: { email: "nobody@example.com" } }
    end
    assert_redirected_to user_email_sign_in_path # the same page either way

    assert_enqueued_emails 1 do
      post user_email_sign_in_path, params: { user: { email: @member.email.upcase } }
    end
    assert_redirected_to user_email_sign_in_path
  end

  test "a password reset goes to an account, and to nobody else" do
    assert_no_enqueued_emails do
      post user_password_path, params: { user: { email: "nobody@example.com" } }
    end
    assert_enqueued_emails 1 do
      post user_password_path, params: { user: { email: @member.email } }
    end
  end

  test "a sign-in link signs in, and still asks for the two-step code" do
    token = @member.generate_sign_in_link_token!
    get user_sign_in_link_path(token: token)
    assert_response :success
    post user_sign_in_link_path(token: token)
    assert_response :redirect
    get account_root_path
    assert_response :success

    delete destroy_user_session_path
    secret = HearthAuth::Totp.random_secret
    @member.enable_two_factor!(secret, HearthAuth::Totp.code_at(secret, HearthAuth::Totp.time_step))
    token = @member.generate_sign_in_link_token!
    post user_sign_in_link_path(token: token)
    assert_redirected_to user_two_factor_path
    get account_root_path
    assert_redirected_to new_user_session_path, "not signed in until the code is given"
  end
end
