# A single-use link into a household, emailed or copied by an admin
# (Admin::InvitationsController). Tokens, expiry and accepting come from
# HearthAuth::Invitable; InvitationsController says how someone joins.
#
# Email is optional: without one the invite is a single-use link the admin
# can text, and the person types their own email when joining.
class Invitation < ApplicationRecord
  include HearthAuth::Invitable
  invitation_group :household
end
