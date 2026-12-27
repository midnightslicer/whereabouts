module Account
  class BaseController < ApplicationController
    before_action :authenticate_user!

    private

    def load_account_page
      @user = current_user
      @checklist = GettingStarted.new(current_user, current_household) if current_household
      @wrapped_years = current_household ? Wrapped.years_for(current_user, current_household) : []
    end
  end
end
