module Account
  # The account page: profile, email and notifications, plus Hearth Auth's
  # sign-in sections (passkeys, password, two-step verification), for every
  # member. A failed password change (HearthAuth::Account::PasswordsController)
  # re-renders this page through load_account_page.
  class ProfilesController < BaseController
    before_action :load_account_page

    def show
    end

    def update
      if ProfileUpdate.new(@user, household: current_household, params: params).save
        redirect_to account_root_path, notice: "Profile saved."
      else
        render :show, status: :unprocessable_content
      end
    end
  end
end
