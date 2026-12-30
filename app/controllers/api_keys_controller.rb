# Making and turning off keys for people's own agents (ApiKey), on the
# Agents page. A key is made for the current household, as you; the key
# itself is handed to the page once through the flash, like an invitation
# link. Anyone on the household can turn off any key to it (everyone on a
# household can do everything), and the others hear when one is made.
class ApiKeysController < ApplicationController
  include HouseholdScoped

  rate_limit to: 20, within: 1.hour, only: :create, with: -> {
    redirect_to agents_path, alert: "That's a lot of keys at once. Wait a while and try again."
  }

  def create
    key = current_household.api_keys.new(user: current_user, **params.require(:api_key).permit(:name, :can_change))
    if key.save
      tell_others(key: key)
      flash[:api_key_token] = key.token
      flash[:api_key_id] = key.id
      redirect_to agents_path(anchor: "new-key"), notice: "Made a key for #{key.name}. Copy it now: it won't be shown again."
    else
      redirect_to agents_path, alert: "No key was made: #{key.errors.full_messages.to_sentence}."
    end
  end

  def destroy
    key = current_household.api_keys.find_by(id: params[:id]) or return not_found
    key.destroy!
    if key.user != current_user && key.user.member_of?(current_household)
      Notifier.notify(key.user, category: "household_changes", path: "/agents", household: current_household, tag: "agents-#{current_household.id}",
                      title: "#{current_user.display_name} turned off #{key.name}'s key to #{current_household.name}",
                      body: "#{key.name} can't reach the household any more. Make a new key on the Agents page if it should.")
    end
    redirect_to agents_path, notice: "Turned off #{key.name}'s key. It can't reach #{current_household.name} any more.", status: :see_other
  end

  private

  def tell_others(key:)
    current_household.users.reject { |user| user == current_user }.each do |member|
      Notifier.notify(member, category: "household_changes", path: "/agents", household: current_household, tag: "agents-#{current_household.id}",
                      title: "#{current_user.display_name} connected #{key.name} to #{current_household.name}",
                      body: "#{key.name} is #{current_user.display_name}'s agent. It can #{key.can_change? ? 'read and change' : 'read'} the household.")
    end
  end
end
