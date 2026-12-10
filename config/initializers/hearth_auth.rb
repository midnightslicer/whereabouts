# Sign-in, first-run setup and invitations come from the hearth_auth gem.
# Settings live in the database (Admin > Settings), so most of these are
# lambdas, read each time.
HearthAuth.configure do |config|
  config.app_name = -> { AppSettings.app_name }
  # In development, letter_opener opens sent mail in the browser, no SMTP needed.
  config.email_enabled = -> { AppSettings.smtp_configured? || Rails.env.development? }
  config.url_options = -> { AppSettings.url_options }
  config.account_parent_controller = "Account::BaseController"
  config.account_template = "account/profiles/show"
  # set_current_context (the default) is the only filter in
  # ApplicationController that calls current_user. The others read
  # Current.user, which it sets. A new filter that calls current_user goes
  # here too, or a password sign-in would skip two-step verification.
  config.skip_before_password_sign_in = [ :set_current_context ]
  # The setup and invitation forms: name and color (HearthAuth's email and
  # password come with them).
  config.signup_fields = [ :display_name, :color, :custom_color ]
end
