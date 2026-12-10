# Invitation links: Hearth Auth handles joining as someone new, accepting
# while signed in, and signing in first (HearthAuth::InvitationsController).
# Here: which household they join. People can belong to several households,
# so someone signed in joins with one tap (accept_signed_in?, the default).
class InvitationsController < HearthAuth::InvitationsController
  private

  def find_invitation(raw_token)
    Invitation.includes(:household, :invited_by).find_by_raw_token(raw_token)
  end

  # A color nobody in the household has yet.
  def new_signup_user(attributes = {})
    User.new({ color: User.suggested_color(@invitation.household) }.merge(attributes))
  end

  def join_group(user)
    HouseholdMembership.find_or_create_by!(user: user, household: @invitation.household)
  end

  # Open the household they just joined.
  def after_join(_user)
    session[:current_household_id] = @invitation.household_id
  end

  def accept_signed_in?
    true
  end
end
