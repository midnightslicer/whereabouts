Rails.application.routes.draw do
  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors.
  get "up" => "rails/health#show", as: :rails_health_check

  # Installable app: manifest and service worker (PwaController, no sign-in).
  get "manifest.webmanifest", to: "pwa#manifest",       as: :pwa_manifest,       format: false
  get "service-worker.js",    to: "pwa#service_worker", as: :pwa_service_worker, format: false

  # Sign-in (password, passkey, email link, two-step), first-run setup,
  # invitation links and the account's security actions: Hearth Auth.
  # SetupController and InvitationsController add the household to them.
  hearth_auth_routes controllers: { setup: "setup", invitations: "invitations" }
  post "setup/restore", to: "setup#restore", as: :setup_restore

  # Household switching + the wall (live updates arrive over Action Cable)
  post "switch_household",  to: "households#switch", as: :switch_household
  get  "h/:slug", to: "walls#show",       as: :wall
  # The wall as an installable app of its own (PwaController, no sign-in needed).
  get  "h/:slug/manifest.webmanifest", to: "pwa#wall_manifest", as: :wall_manifest, format: false

  # Authenticated app
  root to: "dashboards#show"
  post "getting_started/dismiss", to: "dashboards#dismiss_checklist", as: :dismiss_checklist
  post "getting_started/skip/:step", to: "dashboards#skip_step", as: :skip_checklist_step
  post "getting_started/wall_link", to: "dashboards#open_wall_link", as: :checklist_wall_link
  resources :tasks do
    member do
      post :start
      post :pause
      post :complete
      post :cancel
      post :reopen
      post :accept
      post :decline
    end
  end

  # A face, pet or place's photo, by its blob's signed id (photo_tag).
  get "photos/:signed_id", to: "photos#show", as: :photo, format: false

  # Pets and the places they (and people) can be. The two batch flows come
  # before `resources :pets` so "where" and "feed" aren't read as pet ids.
  get  "pets/where", to: "pet_locations#new",    as: :new_pet_location
  post "pets/where", to: "pet_locations#create", as: :pet_locations
  post "pets/where/visibility", to: "pet_locations#visibility", as: :pet_locations_visibility
  post "pets/where/note", to: "pet_locations#note", as: :pet_location_note
  get  "pets/feed",  to: "feedings#new",         as: :new_feeding
  post "pets/feed",  to: "feedings#create",      as: :feedings
  resources :feedings, only: :destroy
  resources :location_reports, only: :destroy
  resources :pets do
    member do
      post :away
      post :back
      post :seen
    end
    # Follow / unfollow: notifications when it's moved or fed.
    resource :subscription, only: [ :create, :destroy ], controller: "pet_subscriptions"
  end
  resources :locations, except: :show
  # Your calendars, synced onto your schedule (CalendarFeed), and choices
  # for every date of one of their events (CalendarSeries).
  resources :calendar_feeds, path: "calendars", only: [ :index, :create, :update, :destroy ] do
    post :sync, on: :member
  end
  resources :calendar_series, only: [ :edit, :update ]
  # Your regular work hours (optional) and days off.
  resource :work_schedule, only: [ :edit, :update ]
  post   "days_off",     to: "days_off#create",  as: :days_off
  delete "days_off/:id", to: "days_off#destroy", as: :day_off
  resources :people, only: :show do
    # Admins: someone else's profile (ManagesPerson).
    resource :profile, only: [ :edit, :update ], controller: "person_profiles"
  end
  post "people/me/location", to: "people#locate", as: :locate_me
  post "people/me/status", to: "people#set_status", as: :status_me

  # Whereabouts Wrapped: a year in review, yours (or, once you've both
  # watched your own, someone else's), and where you are with it.
  scope "wrapped/:year", constraints: { year: /\d{4}/ } do
    get  "/", to: "wrapped#show", as: :wrapped
    get  "people/:person_id", to: "wrapped#show", as: :person_wrapped
    post "closed", to: "wrapped#closed", as: :closed_wrapped
    post "hidden", to: "wrapped#hidden", as: :hidden_wrapped
    post "viewed", to: "wrapped#viewed", as: :viewed_wrapped
  end

  # Devices that get push notifications (always the signed-in person's own).
  resources :push_subscriptions, only: [ :create, :destroy ] do
    collection do
      post :test
      post :unsubscribe
      post :renew
    end
  end

  # "Unsubscribe from these emails": signed token, no sign-in (GET confirms, POST unsubscribes).
  get  "notifications/unsubscribe/:token", to: "notification_unsubscribes#show",   as: :notification_unsubscribe,
                                           constraints: { token: /[A-Za-z0-9_\-=]+/ }
  post "notifications/unsubscribe/:token", to: "notification_unsubscribes#create", constraints: { token: /[A-Za-z0-9_\-=]+/ }

  # Everyone's own account: profile, notifications. Email, password,
  # passkeys and two-step verification come from hearth_auth_routes.
  namespace :account do
    root to: "profiles#show"
    resource :profile, only: :update
    # "What's new" closed: don't show it again until the next version.
    resource :changelog, only: [] do
      post :seen
    end
    # How you hear about updates: devices, and push/email per kind of update.
    resource :notifications, only: [ :show, :update ] do
      post :pause
      post :resume
    end
  end

  # Admin namespace (admin check in Admin::BaseController)
  namespace :admin do
    root to: "households#index", as: :root
    resources :households, only: [ :index, :create, :edit, :update, :destroy ] do
      resources :memberships, only: [ :update, :destroy ]
    end
    resources :invitations, only: [ :index, :new, :create, :show, :destroy ] do
      post :resend, on: :member
    end
    resources :users, only: [ :index, :update, :destroy ] do
      post :reset_security, on: :member
      post :password_link, on: :member
    end
    resource :settings, only: [ :show, :update ] do
      post :test_email, on: :collection
    end
    # The whole app as a zip (Backup); restoring is on a fresh server's setup page.
    resource :backup, only: [ :show, :create ]
    post "backup/restore", to: "backups#restore", as: :backup_restore
  end
end
