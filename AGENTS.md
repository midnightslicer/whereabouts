# AGENTS.md

Guide for AI assistants and humans working in this repo.

## What this is

**Whereabouts**: a multi-household family status board on Rails 8.1 + SQLite.
Each person has their own account (Devise, through the `hearth_auth` gem); accounts join **only via email
invitation** (no open signup). Members manage household-scoped tasks (including
recurring ones), and everyone sees a live auto-updating dashboard of who's busy.
A wall view (`GET /h/:slug`, sign-in required: a member of that
household, else 404; the slug only names the household) is meant for a
wall-mounted iPad / browser home page that stays signed in: a section per place someone (or a
pet) is right now (`Whereabouts`, busiest first, ties in place order), with their status cards, then
"Somewhere else", each a full-width band (`wall-place`: the name and
`wall-count` in a fixed left column, then same-size tiles, `--tiles`
across in every band so they line up); read-only, and
`wall_fit_controller.js` picks `--tiles` and the scale (up to 1.5×) that
fill the screen, since it can't scroll. It keeps its layout unless
another is clearly bigger, and animates live changes (FLIP by element id:
`dom_id(location, :wall_place)`, person cards, `dom_id(pet, :wall_pet)`). Sign-in comes from the
[Hearth Auth](https://github.com/midnightslicer/hearth-auth) gem: passwords,
passkeys (WebAuthn), emailed sign-in links, and optional TOTP two-step
verification. Deploy: Docker + Kamal.

Stack: Rails 8.1, propshaft (raw CSS, no CSS framework), esbuild via
jsbundling (`npm run build`), SQLite at `storage/production.sqlite3`,
Puma behind Thruster, letter_opener in dev, SMTP from Settings (or `SMTP_*`
env) in production. Live updates are Turbo Streams over Action Cable
(solid_cable in production).

## Running locally

```sh
bin/rails db:prepare        # create/migrate the database
bin/rails server            # app on http://localhost:3100 (this app's dev port; always use it)
bin/dev                     # or: npm run build for JS + rails server
```

First visit redirects to `/setup` (Hearth Auth's `SetupGate`): one page that
names the household and creates the first admin (the only account creation
path besides invitations). Outside development it first asks for a setup code
printed in the server log at boot (`bin/rails setup:code` prints it again), so
whoever finds a fresh server can't claim it. SMTP is optional and lives in Admin > Settings.
The setup page can instead restore a backup zip (Admin > Backup on another
server; see `Backup` below).

## Where things live

- `app/models/`: `User` (`HearthAuth::Authenticatable`: Devise, passkeys,
  two-step, sign-in links, `session_token`; see Security model; plus
  `color` and `admin`, which are Whereabouts' own), `Household`
  (`slug`, from its name and editable by an admin, is its wall URL; `member_statuses` loads every
  card's tasks in one query; `broadcast_member_cards`, batched per request by
  `Household.batching_cards`; `board_members` and `places` load the people,
  with work hours, days off and photos, and the places, with photos, once per
  page: pass them to `member_statuses(members:, places:)`, `by_house`,
  `Whereabouts` and `PersonSchedule` rather than letting each query again.
  `ApplicationRecord.preload_from(known, records, associations)` preloads
  while taking whatever is in `known` from memory; the signed-in person is
  `Current.user` itself in `board_members`. A changed card loads only its
  own person, and no card is ever cached: what it says depends on who's
  looking and the minute), `HouseholdMembership` (`home`: the house, a household location, they
  live in; `Household#by_house` groups people by it for the family
  view; the dashboard instead groups by `Whereabouts`, with
  `sections(first: current_user)` putting the viewer's section, even
  "Somewhere else", on top),
  `Invitation` (`HearthAuth::Invitable`, `invitation_group :household`:
  SHA-256 token digest, expiry, optional email, atomic `accept!`), `Task` (a schedule item: a *to-do* with no time, optionally
  `due_on` a day, or an *event* with `starts_at`/`ends_at` and a `place`;
  `availability` free/text/busy says how reachable the person is while it's
  on; `private` items show only "Busy" to anyone but their assignee and
  creator (`visible_to?`, `title_for`; a nil viewer, as on person cards and
  the wall, never sees them); an event whose `place` names a household
  location links to it (`location_id`), and while it's on that's where the
  person shows as being (`whereabouts`, the `:at` in member statuses; a typed
  place that isn't a location sets `:away` instead, which puts them under
  "Somewhere else"; the card's "Next:" is later today only, on the
  household's clock even when a job renders the card); status enum `planned`, `in_progress`, `undone`, `completed`;
  `started_at` stamps "doing it now"; recurrence, with `roll_forward!`
  moving ended recurring events on (`next_task` points at the copy a
  finished one spawned); `doable_by?`: only whoever it's for (anyone, if
  it's for anyone) starts, finishes, skips or brings it back
  (`complete!` is to-dos only: an event just ends, so it can be skipped but
  never marked done; `reopen!`/`reopenable?`, to-dos only: a repeating one deletes its
  untouched next copy), while whoever added it can edit or delete it
  (`editable_by?`); `place_choice`/`place_other` are the form's "Where"
  menu (a location's name, or `Task::OTHER_PLACE` and a typed place that
  never becomes a location); broadcasts cards and assignee
  notifications after commit), `TaskAssignment` (who an item is for: `accepted`,
  `pending` when it clashed with their schedule, or `declined`; several
  people can share one item, and none means "for anyone";
  `conflicts_for(task, user, viewer:)` checks their events and work hours,
  labeled as the viewer may see them: `TaskAssigner` passes the saver, so
  someone's private event reads "Busy"), `TaskAssigner`
  (places people on save, notifies them, and writes the flash that says
  what happened), `PersonSchedule` (one person's now / to-dos / today /
  later (the next `COMING_UP_DAYS`, 3; `later_count` is the rest) / done / waiting for their OK / following up; `PersonSchedule.for_family`
  loads every member's day in one query for the family view;
  `PersonSchedule.current`, open or finished today, is written as two index
  lookups because SQLite answers the plain `OR` by reading every item the
  household ever had), `Setting` (encrypted key/value, cached per request in `Current`),
  `AppSettings` (app name/URL and SMTP, Setting then ENV),
  `Backup` (the whole app as a zip: `manifest.json`, `database.sqlite3`
  copied with SQLite's online backup API, and `files/<blob key>` for every
  Active Storage file; `Backup.write(path)` / `Backup.restore(path)`.
  Restore runs with no users, or over a server in use with
  `replace: true` (Admin > Backup), which first writes what's here to
  `storage/backups/before-restore-*.zip` (`Backup.safety_dir`;
  `Result#safety_copy`, `Result#summary` for the notice). It checks the zip (sizes, integrity, no
  migrations newer than this code), copies the database into the live
  connection, migrates, then clears what this server can't decrypt:
  encrypted columns stay encrypted to the old server's SECRET_KEY_BASE and
  are never written to the zip in the clear, so on new keys two-step is
  turned off, unreadable settings (SMTP password) are deleted, and push
  subscriptions always go, since `storage/.vapid_key` isn't in the zip;
  synced calendars keep their events but lose their address, which their
  owner pastes again.
  A new encrypted column needs handling in `clear_unreadable_secrets`.
  `bin/rails backup:create[path]` / `backup:restore[path]` in
  `lib/tasks/backup.rake`),
  `AppVersion` (the version, `CURRENT`, and `config/changelog.yml`,
  newest first; `users.last_seen_version` says who's seen this version's
  "What's new" (`layouts/_changelog`, a dialog that opens itself once after
  an update; closing it posts `Account::ChangelogsController#seen`; anything
  with `data-changelog-open`, like the version at the foot of the account
  page, opens it again; the layout renders the dialog only while it's unseen
  or on a page that sets `content_for :changelog_button`). New accounts start on the current version. A
  release: bump `CURRENT` and add its entry at the top of the changelog),
  `GettingStarted` (the dashboard checklist), calendar sync (people keep one
  calendar: theirs, copied onto their schedule): `CalendarFeed` (someone's
  secret `.ics` address in one household, `encrypts :url`, shown back only
  as its host; `availability` for its events, `private`; `last_error`,
  `warning`), `CalendarSync` (fetches and parses it with `lib/ical`, then
  makes each timed date from the start of today to `CalendarFeed::HORIZON`
  an event for its owner, found again by series and `tasks.calendar_key`,
  the date first planned for (0 for a one-off, so moving it moves the
  copy), so statuses survive; dates the calendar dropped come off, earlier
  days stay as history; all-day and canceled dates aren't copied; no
  notifications or event reminders, since the calendar app reminds;
  while one at a typed place, not a location, is on, `ScheduleTickJob` reports
  its owner off property with the place as the note until it's over (the
  report's `task` is the event; it's then deleted, so they're back where they were),
  `LocationReport.report_calendar_outings!`, unless they've said where they
  are since it started, and private ones never) and
  `CalendarSeries` (every date sharing a UID, which is how a calendar
  repeats: `availability`, `location` (or a typed `place`, the page's
  "Other…") and `hidden` chosen once apply to
  every date, `refresh_tasks!` applying them without a fetch from the
  `calendar_*` columns it remembers; `place_from` turns a LOCATION into a
  place, never a link or phone number, and `location_named_in` finds a
  household location in it, the whole or a comma-separated part; an event
  the calendar shows as free is Free to call), and the pets feature:
  `Location` (a place: house/yard/pasture/pool/other, with a photo),
  `Pet` (species, birthday, `meals_per_day`, `feeding_notes`, `home` =
  where it sleeps; `away_since` for pets that come and go: `Pet.here` is
  what every list but the Pets page's Away section uses; `Pet.statuses` loads every card's state in a few
  queries into `PetStatus`; `on_where_page` false keeps a pet that never
  moves off the Where board), `PetBoard` (the Where board's places and
  zones), `LocationReport` (polymorphic `subject`: Pet or
  User; the newest per subject is where they are; `latest_for`; `spot`
  inside/outside, houses only), `Feeding`,
  `PetSubscription` (follow a pet), and `PetCheckIn`, the form object behind
  both batch flows ("Report where" and "Feed": pick pets, maybe a place,
  comment) which also notifies followers. `concerns/small_photo.rb`
  (`small_photo :avatar`) is the one way to give a model a photo.
- Whereabouts Wrapped (`/wrapped/:year`): `Wrapped` adds up a household's
  year from the history the app keeps (nothing is stored; private items are
  never counted; a status counts whether set by hand, by an event (synced ones
  included) or by a day's work hours),
  `Wrapped::Story` is one person's pages, the family's first and then their
  own (`FAMILY_PAGES`, `PERSON_PAGES`: a badge says which, and on their own
  pages the family goes in a `wr_family` box) and everyone's awards, leaving
  out any with nothing to say (an award is for fun: it says what it's
  for, never how it was won), and `WrappedView` is where someone is with a year (`closed_at` the
  popup, `hidden_at` the home page banner, `viewed_at` the last page). A year
  is out from January 1 of the next on the household's clock
  (`Wrapped.latest_year`), for whoever had joined by then; development shows
  the year still going (`config.x.wrapped_preview`), and `bin/rails
  wrapped:reset` makes it pop up again. Someone else's opens only once you've
  both watched your own, else 404. Its pages (`views/wrapped/_<page>`) have
  their own layout, `wrapped.css` (everything sized in `--u` so a page always
  fits; `wr-*` classes; `--wr-*` tokens, the same in light and dark, in
  application.css with the package and the banner) and the `wrapped` and
  `wrapped-popup` controllers (`bundles/wrapped`). A year keeps the look it
  arrived in (`Wrapped::VISUALS`): a frozen year renders from its own
  templates (`views/wrapped/<year>/`) and stylesheet (`wrapped-<year>.css`,
  carrying that year's copy of the `--wr-*` tokens and the package at the
  door; linked by the pages and by the home page's teaser), and its partials
  point at their own directory. Never edit a frozen set; new years use the
  current set (`views/wrapped`, `wrapped.css`, application.css's tokens) and
  get their own freeze when the next Wrapped is out.
- Sign-in is the `hearth_auth` gem (pinned to a tag in the `Gemfile`; its
  README says how to update it): `hearth_auth_routes` in `config/routes.rb`
  draws sign-in (`/users/sign_in` offers passkey, emailed link or password),
  the password and two-step pages, password reset, `/setup`,
  `/invitations/:token` and the account's password, passkey, two-step and
  recovery code actions. `HearthAuth::Totp`, `HearthAuth::WebAuthn`, the QR
  code, `Passkey` and the passkey Stimulus controllers (`registerHearthAuth`
  in `bundles/account.js`) live in the gem; don't copy them back. Settings
  are in `config/initializers/hearth_auth.rb`, Whereabouts' wording in
  `config/locales/hearth_auth.en.yml`, and its own parts of the gem's pages
  in `app/views/hearth_auth/` (the household field and restore card on
  setup, the invitation intro, the name and color fields). Fix sign-in bugs
  in the gem, not here.
- `lib/`: `web_push/` (see Push), `ical/` and rake tasks. `Ical` is
  RFC 5545 on the standard library: `Parser` (unfolding, quoted
  parameters, escapes; VEVENTs only, alarms skipped), `Event` (times read
  by TZID name: IANA, Rails or the common Windows names, else the feed's
  X-WR-TIMEZONE, else the household's; not from VTIMEZONE rules),
  `Occurrences` (repeat rules by the `rrule` gem, EXDATE, RDATE, moved
  and canceled dates by RECURRENCE-ID; more often than daily, or a rule
  rrule can't read, shows its first date only and is counted in
  `unrepeatable`) and `Fetch` (http(s) and webcal only, no userinfo; the
  host resolved once, refused unless every address is public, the
  connection pinned to it; 3 redirects, 10s timeouts, 5 MB;
  `CALENDAR_ALLOW_PRIVATE_HOSTS=true` lets a home server reach a calendar
  on its own network; errors name the host, never the address). Tests
  replace the network with `Ical::Fetch.transport`; `test/fixtures/files/calendar.ics` is
  a made-up calendar with the shapes real feeds send.
- `app/controllers/application_controller.rb`: the first-run gate
  (`HearthAuth::SetupGate`), `Current.user` / `Current.household` (from
  `session[:current_household_id]`), and `render_json_error` /
  `rate_limited_json` for the push endpoints.
- `SetupController < HearthAuth::SetupController` (`after_first_account`
  makes the household and saves the app name and URL; `restore`) and
  `InvitationsController < HearthAuth::InvitationsController` (`join_group`
  adds the membership, `after_join` opens that household; people can be in
  several households, so someone signed in joins with one tap).
  `app/controllers/account/`: every member's profile; the page renders the
  gem's `hearth_auth/account/security` (email, passkeys, password, two-step:
  changing email is the gem's, a link to confirm it while email works), and
  `load_account_page` is what a failed email or password change re-renders.
  Devise's emails are the gem's `HearthAuth::DeviseMailer`, an
  `ApplicationMailer` (our From and layout).
- Pets & people: `PetsController`, `PetLocationsController` (GET/POST
  `/pets/where`: the board (tap pets, then a place; a mouse can also drag),
  whose moves post as turbo stream requests answered with just the flash;
  `off_property` puts pets off property; `visibility` picks which pets it
  shows), `PetsController#seen` (a card's Seen button:
  `LocationReport#confirm!` repeats the latest report, minus its note, so
  "Seen …" is fresh), `FeedingsController` (`/pets/feed`; a card's one-tap Fed
  button posts `quick=1` and stays on the page), `LocationsController`,
  `PeopleController` (`show` redirects to the person's day on the
  Schedule, which is their profile; `locate` sets *your own* location only,
  from the "I'm at" chips and the note box under them (`note`: a report at
  the place you're shown at, with the note): it never reads a person from params),
  `PetSubscriptionsController`, `CalendarFeedsController` (`/calendars`:
  your calendars in this household, add (synced at once and kept only if
  that works), default status, Sync now, remove; another person's is a
  404) and `CalendarSeriesController` (one event's choices for every date;
  a calendar copy's pencil on the schedule goes there with
  `from=schedule`, and `TasksController#edit`/`update` send calendar copies
  there too, or away for anyone but their owner, admins included). They
  include `concerns/household_scoped.rb` (sign-in, household, creator-or-admin
  deletes, whitelisted `return_to`). Anyone in the household can add and edit
  pets and locations; deleting is for whoever added it or an admin.
- `app/controllers/admin/`: admin-only area (households + wall link and
  members, invitations, people, settings, backup; Settings also shows whether push
  and email work, the device count and the last failed push; Backup
  (`BackupsController#create`) builds the zip in `tmp/backups`, deleting
  ones over an hour old, and sends it); `BackupsController#restore`
  restores over everything (typed `RESTORE`, `data-turbo-confirm`, rate
  limited, signs the admin out). `SetupController#restore` takes a
  zip on the setup page (behind the setup code, rate limited) and sends
  everyone to sign in. `walls_controller.rb`: the wall (signed in).
- `config/initializers/mailer.rb` + `app/mailers/app_mail_delivery.rb`: SMTP
  is read at send time (`:app_smtp` delivery method), so settings changes
  apply without a restart; email links use `AppSettings.url_options`. The
  settings page never renders the saved SMTP password.
- `hearth.css` (the `hearth_ui` gem, loaded first in both layouts) has the
  shared tokens, dark theme and classes; a change every Hearth app should
  have goes there. `app/assets/stylesheets/application.css`: only
  Whereabouts' own styles, plus
  `kiosk.css`, whose every rule is scoped to `body.kiosk` (the wall view).
  All are served by Propshaft; the layouts name the files they link, and
  only the wall's links `kiosk.css`. On a phone every text input,
  select and textarea is at least 1rem, or iOS zooms in on focus. The class vocabulary is the contract
  with the views — reuse it, don't invent new classes:
  - shell: `nav`/`nav-inner`/`nav-brand`/`nav-links`/`nav-user`, the account
    menu `user-menu` > `user-menu-button` (> `nav-avatar`) + `user-menu-panel`
    (> `user-menu-header`), closed by the `menu` Stimulus controller,
    `container`, `page-header`, `page-intro`, `household-switch`; on a phone
    (< 720px) `nav-links` give way to the `tab-bar` along the bottom
    (`layouts/_tab_bar`, `tab-bar-link` > `tab-bar-icon` + `tab-bar-label`;
    both lists come from `nav_pages`), which the `tab-bar` controller slides
    away while you scroll down (`tab-bar-hidden` on `<html>`); pages with
    `sticky-actions` don't show it, and `--tab-bar-h` lifts the container's
    end and the toasts above it
  - messages: `flash-stack` (the always-present `#flash` container that
    flashes render into, inside `overlay-stack` with the toasts, so flashes
    float over the page instead of pushing it down), `flash-notice toast`,
    `flash-alert toast` (the `toast` controller dismisses notices after 4s; alerts stay until closed, `delay 0`; no countdown while a modal dialog is open)
  - forms: `form-card`, `form-field` (also on a `fieldset`), `form-actions`,
    `btn` + `btn-primary`/`btn-danger`/`btn-quiet`/`btn-small`, `devise-links`
  - tables: `table-wrap` (scroll container) + bare `table`, `table-actions`
  - `card-link`: a card's main link, stretched over the whole card (the
    person, pet and place cards and the schedule's family columns); the
    card's own buttons and links sit above it
  - components: `dashboard-grid`, `person-card` > `person-identity` >
    `person-avatar` + `person-meta` > `person-name`, then
    `person-status` (> `person-now`), `person-next`; `status-chip status-*`
    and `status-chip avail-free|avail-text|avail-busy` (availability);
    `task-meta`, `task-recurrence`, `task-actions`; the schedule:
    `people-switch`, `quick-add` (> `quick-add-row`, `quick-add-more`),
    `now-banner`, `schedule-columns`, `sched-list` > `sched-item`
    (`sched-todo`/`sched-event`, `is-<status>`, `is-past`, `is-now`) >
    `sched-check` or `sched-time`, `sched-body` (`sched-title`, `sched-meta`,
    `sched-notes`), `sched-actions`; `done-today`; `family-grid` >
    `family-column` (`family-person`, `family-now`, `family-day`,
    `family-todos`); `avail-options`, `form-row-3`, `form-hint`;
    `invite-banner` + `invite-actions`; `color-picker` > `palette` > `swatch`
    and `custom-color`; `avatar-picker` > `avatar-preview` + `avatar-controls`, and the
    `crop-dialog` (`crop-hint`, `crop-stage` canvas, `crop-zoom`); `checklist` > `checklist-header` + `checklist-steps`
    > `checklist-step` (`is-done`) > `checklist-mark` + `checklist-body`.
  - pets & profiles (the pattern for new features: a card says what's true
    now and puts the next action one tap away; batch actions are "pick
    tiles, then a button that says what will happen"): `header-actions`,
    `empty-state`, `pet-grid` > `pet-card` > `pet-identity`
    + `pet-facts` (`pet-where`, `report-comment`, `pet-fed` > `meal-pips`;
    with `grouped:` (the dashboard) a pet at a location shows its `spot-chip`
    and "Seen …" instead of the place, which its section names);
    `person-where` (only off property: on the dashboard and wall the section
    heading names a household location, so the card doesn't repeat it), `birthday-cake`; `profile-header` > `profile-avatar` +
    `profile-heading`; `profile-panels` > `panel`;
    `place-now`, `place-photo` (rounded square; discs are for faces),
    `place-grid` > `place-card` (the `place-photo` a banner across its top)
    > `place-body` + `here-now`; `history` >
    `history-item` > `history-mark` + `history-body`; tile pickers
    `picker-field` > `picker-shortcuts` + `pick-grid` > `pick-tile`
    (`pick-check`, `pick-name`, `pick-meta`, `pick-place`, `pick-add`) driven
    by the `picker` Stimulus controller (`pick-grid-pets`: the feed page's
    compact row tiles); the Where board `move-board` > `move-place`
    (`is-house`) > `move-place-name` + `move-zones` > `move-zone`
    (`move-zone-label`, `is-over`) > `move-pet` (`is-selected`,
    `is-dragging`), `move-off` (the Off property row, last), `move-step`
    (`is-active`, `is-nudged`; > `move-step-text` + `move-step-cancel`: the
    sticky "what to tap next" bar), `move-drag-hint` (fine pointers only),
    `move-ghost`, `move-note`, `move-done` (Done: back where you came from, else Pets), `move-manage`,
    driven by the `move-board` controller (tap pets then a zone; dragging
    is mouse only, since on touch it fought with scrolling); `move-zones` wrap (auto-fit columns) so the board fits a
    phone: under 480px a house keeps its three zones side by side, its
    "Here" zone (`move-zone-plain`) takes a row, and pet names wrap;
    `kind-options` > `kind-option`;
    `spot-chip` (`is-inside`/`is-outside`/`is-penned`, from `spot_chip`; the wall's `wall-pet-chips` and the dashboard's pet cards), `feeding-notes`, `form-row`, `form-card-wide`, `sticky-actions`,
    `btn-wide`, `danger-zone`; pickers group pets by type (`pick-group`; no All/None buttons). Pet types are a
    menu (`Pet.kinds_for`: defaults plus the household's own, "New type…"),
    and house choices on the pet and profile forms are `shared/_location_picker`
    tiles (`blank_label` adds a "Not set" tile). The "I'm at" bar's note is
    `where-note`; a to-do someone else must check off has a `sched-check
    is-locked`. "Off property" is a `LocationReport` with no location
    (people from the "I'm at" chips, pets from the Where board). A pet
    card's Seen button is `pet-seen`. Partials: `shared/_photo_picker`,
    `shared/_pet_picker`, `shared/_location_picker`, `shared/_history`,
    `pets/_pet_card`, `shared/_live`.
  - account & auth: `account-section`, `admin-tabs`, `copy-field`,
    `inline-form`, `inline-check`, `help-details`, the `--qr-*` tokens (the
    sign-in, passkey and two-step classes are styled by the gem's
    `hearth_auth.css`, loaded in its own tag after `:app`); backups:
    `restore-card` (the setup page's restore `details`), `backup-notes`,
    `restore-over` (Admin > Backup's restore-over-everything section, a
    `danger-zone` with a `flash-alert` warning); what's new:
    `changelog-dialog` > `changelog-body` > `changelog-release`, and
    `app-version` (the account page's version button).
  - notifications: `toast-stack` (the `#notifications` container,
    `data-turbo-permanent` so morph refreshes keep it, in the fixed
    bottom-corner `overlay-stack`) > `flash toast` > `toast-body` (household in `small`,
    then the text), driven by the `toast` Stimulus controller; the
    Notifications page's `push-panel` (a `form-card` whose states are
    `[data-push-target=state][data-state=…]`), `push-steps` lists, the
    push/email table `notification-matrix` (row `th` holds label, hint
    and any `matrix-select`), `matrix-hints`, `quiet-hours`.
  - icons & motion: `icon(:name)` / `icon_label(:name, "Text")` from
    `IconsHelper` render inline SVG with `icon icon-<name>` (add new icons to
    `IconsHelper::ICONS`; each rendering is cached, so the markup must depend
    only on the arguments); `flash_message` renders a flash with its icon.
    Photos render through `photo_tag` (via `avatar_content`,
    `location_picture`, `pet_avatar_content`), which links to
    `PhotosController` and signs each blob's id once per page.
    `btn-success` (Done), `btn-icon` (+ `btn-icon-danger`),
    `person-card.is-busy` (pulsing avatar: not free to call),
    `banner-icon`, `checklist-progress` (`--progress`), and `.confetti` from
    the `celebrate` Stimulus controller. Motion uses the `--ease-*`, `--fast`,
    `--medium` tokens; entrance animations use fill-mode `backwards`, never
    `both`, or the held end frame blocks hover transforms.
  - utilities: `visually-hidden`, `btn-block`, `empty-hint` (an icon, then
    text; text with a link goes in one `<span>` so it wraps as a line),
    `section-title`.
    `[hidden]` is forced to `display: none` because `.btn` sets a display.
  `button_to` renders a `<form>`; inside a flex row the wrapping form is set
  to `display: contents` so the button itself lays out. Add new action rows to
  that selector list.
- **Theming is tokens only.** Every color a component uses comes from a
  custom property on `:root`; light and dark differ solely in the values.
  `@media (prefers-color-scheme: dark)` redefines that token set and nothing
  else — never put a color rule inside it, and never hard-code a hex outside
  the token block, or one theme will be wrong. `:root` also declares
  `color-scheme: light dark` so the UA-drawn parts follow (scrollbars, the
  datetime picker, checkbox glyphs).
- **Each person's color themes the app for them.** `ColorTheme` (OKLCH
  math, `ColorTheme::Oklch`) turns `current_user.color` into the accent
  tokens (their hue, lightness moved until it reads at 4.5:1 or better)
  and faintly tinted neutrals, light and dark (cached per color, so a
  `ColorTheme` is immutable); `ThemeHelper#theme_tokens_tag`
  prints them as a `<style id="theme-tokens">` token block after the
  stylesheet, and `theme_surface` feeds the `theme-color` metas. Signed-out
  pages keep hearth.css's defaults. It's still tokens only: never
  style a component by the user's color outside `--user-color` and these.
- **The wall never stands still** (burn-in): `wall_drift_controller.js` on
  the wall's `<body>` writes `--drift-*` tokens and `data-wall-tone` to
  `<html>` (Turbo's morph refreshes leave `<html>` alone) every 10s, all
  computed from the clock (`app/javascript/lib/oklch.js`): surfaces tinted
  with each member's color in turn (20 min each, gliding), a dark⇄light
  switch every hour as a quick 3s fade, never resting mid-gray where text
  can't read (dark 21:00–07:00), text and chips switching token sets
  with the tone, two wandering background glows, and the board orbiting
  ±8px. kiosk.css reads them with dark fallbacks; transitions as long as
  the tick make it continuous. New wall colors go in kiosk.css's two tone
  token sets (`body.kiosk`, `html[data-wall-tone="light"] body.kiosk`),
  never as fixed hexes on a component.
- Installable app (PWA): `PwaController` (inherits `ActionController::Base`
  directly: no setup gate, no sign-in) serves `/manifest.webmanifest`
  (built in the controller from `AppSettings.app_name`; `Cache-Control:
  no-store`, since its `theme_color`, which Android paints an installed app's
  status and gesture bars in, follows the signed-in person's `ColorTheme` and
  the `scheme` cookie `application.js` sets from `prefers-color-scheme`; the
  layout links it with `crossorigin="use-credentials"`) and
  `/service-worker.js` (`app/views/pwa/service-worker.js.erb`, `Cache-Control: no-cache`). The worker precaches only `public/offline.html`
  and keeps the digested scripts and stylesheets it serves (the same for
  everyone); everything else comes from the network, falling back to the
  offline page for failed full-page navigations (the wall's too). It never
  caches HTML, photos, Turbo or `/cable`, so nothing private outlives signing
  out. `offline.html` retries by itself (on `online`, and
  every 20s while visible) so a wall tablet recovers unattended. Its cache
  version is a digest of the worker, the offline page and those files' names,
  so changing any ships a new worker, which deletes the old cache. `application.js` registers it on pages that
  link a manifest. The wall is installable on its own:
  `/h/:slug/manifest.webmanifest` (`PwaController#wall_manifest`, id,
  start_url and scope `/h/<slug>`, `display: fullscreen`, the dark
  `icon-wall-*` icons, `Cache-Control: no-store`). It names the household
  only for a signed-in member (the wall layout links it with
  `crossorigin="use-credentials"`), else the app; it never looks a slug up
  for anyone else. The wall gets no push metas, push-sync or toasts.
  The manifest colors, the wall's starting `theme-color` and `offline.html` repeat a
  few token hexes because they can't read CSS: change them with the tokens.
- Agents & API: `Api::V1::*` is the JSON API people's own agents use, under
  `/api/v1` with an `ApiKey` (`Authorization: Bearer wa_…`) that reaches one
  household as the person who made it (`can_change` gates every write). The
  Agents page (`AgentsController`, `ApiKeysController`, in the account menu)
  makes and turns off keys and downloads the skill; `AgentSkill` renders
  `app/views/agents/skill/*.text.erb` (SKILL.md + `reference/api.md`) as a zip
  or via `GET /api/v1/skill`, versioned by a digest of the templates and sent
  on every API answer (`X-Skill-Version`). The API reuses the pages' models
  (so `PetCheckIn`, `TaskAssigner`, `doable_by?`/`editable_by?`/`visible_to?`
  all apply); people report only themselves (`/people/me/*`), and it never
  reaches invitations, accounts, calendars or work hours. The skill's
  description triggers on everyday phrasing ("my dog is home", "fed Bella")
  and instructs the agent to read `GET /api/v1` and ask which pet/place the
  user means when several match — deciding "my dog / my home" is the agent's
  job, not the app's. Every API write logs an `AgentAction` (human owner +
  agent name + subject snapshot): notifications and boards credit the
  human, and history (pet history, task page, Agents page activity)
  says "via <agent>" only. Wrapped's `agent_augmented` role ("Agent
  Augmented") goes to whoever used an agent for the most items.
  **When you add or change an API route, update
  `api.text.erb` (and `skill.text.erb` if how an agent should work changes)
  in the same change.** Leaving a household deletes that person's keys
  (`HouseholdMembership#after_destroy`).
- Notifications: `Notifier.notify(user, category:, title:, body:, path:,
  household:, tag:, urgent:)` is the only way to tell someone something
  happened (`TaskAssigner`, `Task#notify_people`, `TasksController`
  accept/decline, `PetCheckIn`). It toasts open tabs over
  `[user, :notifications]` and queues a `SendPushJob` per
  `PushSubscription` (a browser's endpoint + encrypted `p256dh`/`auth`).
  Push titles are the household's name; links carry `?household=<id>`,
  which `ApplicationController#switch_household_from_link` turns into a
  household switch (own households only) and a redirect to the clean URL.
  Pass `task.title_for(recipient)`, never a bare title. Web Push itself is
  `lib/web_push/` (RFC 8291 encryption, RFC 8292 VAPID, RFC 8030 delivery
  on OpenSSL + Net::HTTP, tested in `test/lib` with the RFC vector); only
  https endpoints on `WebPush::ALLOWED_HOSTS` are ever saved or posted to.
  `PushKeys` holds the VAPID key: `VAPID_PRIVATE_KEY` (+ optional
  `VAPID_PUBLIC_KEY`) or `storage/.vapid_key`, generated on first use;
  `bin/rails push:keys` prints the public key. `PushSubscriptionsController`
  (create = upsert by endpoint, moving it to whoever is signed in; test;
  unsubscribe; destroy) only ever touches `current_user`'s devices. Tests
  fake the push services with `FakePushService` (test_helper).
- Notification settings, per person (not per household): a
  `NotificationPreference` row per category (`push`, `email`;
  `NotificationPreference::CATEGORIES` holds the labels, display order and
  defaults, and a missing row means the defaults), plus
  `users.reminder_lead_minutes`, `digest_hour`, `quiet_hours_start`/`_end`
  (minutes after midnight on the household's clock) and
  `notifications_paused_until`. `Notifier` applies them: toast always;
  push if chosen, not paused, and outside quiet hours unless `urgent:`;
  email (`NotificationMailer.update`, one per update) if chosen and
  `AppSettings.smtp_configured?`. A new kind of notification needs a
  category added there first (an unknown one raises). The page's update
  never touches a column that's disabled (no SMTP, no VAPID key), and
  reads no user id from params. Every email has "Unsubscribe from these
  emails" (`NotificationUnsubscribe` signed token, no sign-in; GET
  confirms, POST unsubscribes, also the RFC 8058 `List-Unsubscribe-Post`
  target, so CSRF is off for it).
- Reminders on the clock: `ReminderJob` (production, every minute, next to
  `ScheduleTickJob`) sends event reminders (not for calendar copies) to accepted assignees at their
  `reminder_lead_minutes`, and the morning to-do digest at their
  `digest_hour` on the household's clock (only if they want push or email
  for it, and only if something is due). Each is claimed first in
  `reminders_sent` (`ReminderSent.claim`; unique on user, household, kind,
  `COALESCE(task_id, 0)` and the occurrence's start, because SQLite treats
  NULLs as distinct), so double ticks never repeat one. A reminder's push
  expires when its event starts (`Notifier.notify(ttl:)`).
- Push in the browser: `app/javascript/lib/push.js` (subscribe, sync,
  unsubscribe; reads the `push-key` / `push-user` metas the app layout
  prints for signed-in people), the `push` controller (the Notifications
  page at `/account/notifications`, `Account::NotificationsController`:
  unavailable / unsupported / iOS-install-first / turn on / blocked / on
  with "Send a test" / local: notifications allowed but the browser's push
  service refused, as Brave on a computer does by default, remembered in
  localStorage `push-unavailable`), `push-sync` (every page: re-registers after a key
  change or a different person signing in on the device, never prompts),
  `push-nudge` (the dashboard and pet banner `shared/_notifications_banner`,
  hidden until it can help, links to the page) and `toast` (where there's
  no push subscription, a background tab shows the toast as a system
  notification itself, if `Notifier` set `alert`: the same push/pause/quiet
  hours rule). The goal is no "use another browser": any major browser on
  Android, desktop Chrome/Edge/Firefox/Chromium push, Brave the local
  fallback, iPhone via the Home Screen app. The service
  worker always shows a push (generic text if the payload is unreadable),
  only opens same-origin paths, never takes over a wall tab, and re-posts
  a replaced subscription to `POST /push_subscriptions/renew`, authorized
  by the old endpoint (no session, no CSRF token in a worker).
- App icons: `public/icon.svg` is the source; `icon.png`, `icon-192.png`,
  `icon-512.png`, `icon-maskable-512.png` (glyph inside the 80% safe zone,
  solid background) and `apple-touch-icon.png` (180px, opaque) are
  generated from it once and committed. `icon-wall.svg` and the
  `icon-wall-*` / `apple-touch-icon-wall.png` set are the wall's dark
  variant, made the same way; `badge-96.png` is the white glyph Android
  shows in the status bar (any SVG renderer: `rsvg-convert`,
  ImageMagick, or a headless browser screenshot). Nothing renders at runtime.
- `entrypoint.sh` / `Dockerfile` / `compose.yml` / `config/deploy.yml`:
  production shipping (Kamal 2, Thruster on port 3000 in front of Puma on
  3001, Solid Queue inside Puma). The entrypoint generates
  `storage/.secret_key_base` on first boot when neither `SECRET_KEY_BASE`
  nor `RAILS_MASTER_KEY` is set, then runs `bin/rails db:prepare` (so
  migrations run on every boot). `config/deploy.yml` takes every
  deployment-specific value from the environment (`.env.kamal`, ignored;
  `.env.kamal.example` lists them): never hard-code a server, domain or
  account in a tracked file. `config/deploy.test.yml` is a destination
  layered over it (`bin/kamal … -d test`): service `whereabouts-test` at
  `test.<DEPLOY_DOMAIN>` with its own `whereabouts_test_storage` volume, on
  the same server and kamal-proxy as production. Secrets both read are in
  `.kamal/secrets-common` (Kamal reads `.kamal/secrets.<destination>` instead
  of `.kamal/secrets` for a destination).

## Conventions

- **Keep packages to a minimum: write it yourself.** Before adding a gem or
  npm package, see whether Rails, the Ruby standard library or a few dozen
  lines of our own can do the job (`lib/web_push` is RFC 8291/8292/8030 on
  OpenSSL + Net::HTTP; there's no image library). Add a package only for
  something genuinely hard to get right, justify it (what it does that we
  can't reasonably write, its dependencies, maintenance and open issues),
  and get the go-ahead first. Today's exception: `rrule` (calendar repeat
  rules; depends only on activesupport); the `.ics` parsing around it is
  ours (`lib/ical`).
- Items belong to people through `task_assignments`, never a column on
  `tasks`. Only accepted assignments put an item on someone's day, card
  and availability. `Task.for_person(user)` / `for_anyone` are the scopes;
  `Task.create!(assigned_to: user)` is shorthand for one accepted person.
  `follow_up` keeps an item on its creator's list ("Following up") and
  sends them its status changes.
- **Pets and locations are archived, never deleted, from the app**
  (`archive!`, `archived_at`): `household.pets` / `household.locations`
  are the active ones; `all_pets` / `all_locations` include archived ones,
  and reports, feedings and events keep pointing at them, so history
  survives. Keep data that charts will need (who, what, when) rather than
  overwriting or deleting it. The history tables: `location_reports` (`spot` inside/outside at
  houses, `penned` only outside at a house) and
  `feedings` (append-only; undo deletes a mistaken row), `tasks`
  (`finished_at`, `finished_by`), `task_assignments`, `pet_visits` (each
  stretch a pet is here; `pets.visitor` marks dogs we sit), `residences`
  (who lived in which house when), `work_schedule_versions` (a copy per
  save), `days_off`. Where someone was because of an event comes from the
  task's time, people and `location_id`.
- **Household scoping is mandatory** on every task query: filter by
  `Current.household.id` (the wall too: the slug only picks one of your households). Non-members get
  404, not 403: call `not_found` (ApplicationController), not `head :not_found`, so a
  browser gets `public/404.html` (also Rails's page for unknown routes) and fetch/Turbo
  Stream requests an empty 404.
- **Invitations are the only join path.** Devise `:registerable` is off (no
  `/users/sign_up`); accounts come from an invitation link, the
  setup wizard (first admin only), or a restored backup (onto a server
  with no accounts, or by an admin over everything from Admin > Backup).
- **Admins can manage other members' details** (profile, house, work
  schedule, days off) through `concerns/manages_person.rb`: those pages
  act on `managed_person`, yourself unless an admin passes `person_id` for
  a member of the current household (anyone else gets 404).
  `PersonProfilesController` is the admin's "Manage profile" page; the
  profile form (`shared/_profile_form`) and its save (`ProfileUpdate`) are
  shared with the account page. Sign-in security is never managed this way.
- **Checkboxes and radios are drawn by CSS** (`appearance: none`, check mark and
  dot as clip-paths in the tokens); toggles that should read as chips put
  the input inside a label with `opacity: 0` (`who-chip`,
  `follow-up-check`, `kind-option`, `pick-tile`).
- **Modern web platform, per Modern Web Guidance** (the `modern-web-guidance`
  plugin: search it before front-end work; 1.3 was a sweep). What it set up:
  - Page shell (`layouts/application`): `<html lang>`, `.skip-link` to
    `main#content` (`tabindex=-1`), `nav.nav[aria-label=Main]`, `#announcer`
    (the only live region, permanent: announce with `lib/announce.js`,
    never `role=status`/`alert` or `aria-live` on flashes or toasts),
    `layouts/_confirm` (`dialog#confirm.confirm-dialog`), and
    `.overlay-stack[role=region]`. After an *advance* visit `application.js`
    focuses the new page's `main h1` (not on replace/restore, so morphs
    never move focus); a page that wants a field focused uses `autofocus`.
  - `data-turbo-confirm` opens `#confirm` (`Turbo.config.forms.confirm`):
    write the message as a question; the button takes the submitter's
    text, else its `title`, else `aria-label`.
  - Dialogs: `closedby="any"` for light dismiss (one pointerdown/up
    fallback in `application.js` for Safari), an `h1` title,
    `overscroll-behavior: contain`, never a body scroll lock. The changelog
    opens with `commandfor="changelog" command="show-modal"` (click
    fallback in its controller). The crop dialog keeps close-request only.
  - Morphs keep `<details open>` and the focused element's `tabindex` as the
    person left them (`turbo:before-morph-attribute` in `application.js`),
    so the server can't open or close a `<details>` by morph; menus close
    themselves on `turbo:before-cache`.
  - Forms: invalid fields get `aria-invalid="true"` from
    `config/initializers/field_error_proc.rb` (no `field_with_errors`
    wrapper); CSS styles `:user-invalid` and `[aria-invalid=true]` together,
    never while focused; `lib/validity.js` keeps `aria-invalid` in step.
    Don't disable a submit to mean "pick something" (`picker` uses
    `setCustomValidity`). `autosubmit` sends pointer picks at once and
    keyboard changes on Enter or blur. Hints are linked by
    `aria-describedby` (`form.field_id(:attr, :hint)`; partials rendered
    more than once take an `id:` local). The availability chips show the
    checked one's hint under them (`avail-host` > `avail-hints` >
    `avail-hint-*`, by `:has()`); `calendar_feeds/_availability` is shared
    by calendars, calendar series and work hours. Identifier fields get
    `autocapitalize=none autocorrect=off spellcheck=false`; fields about
    someone else get `autocomplete=off`. Textareas use `field-sizing:
    content` (3–14 lines). `(pointer: coarse)` fields are at least 1rem.
    "Enter saves" is a `<form>` submit, never `keydown.enter` (IME-safe).
  - Layout: no root font-size (the app layout has
    `<meta name="text-scale">`; the wall doesn't). User or synced text
    containers get `overflow-wrap: anywhere` (the `:where(...)` list near
    `.sched-list`; add new ones). `.sched-list` (`sched`) and `.work-days`
    (`work-days`) are named size containers: lay their rows out with
    `@container`, not viewport queries. "Always show actions" is
    `@media (hover: none)`. Focus never uses `outline: none` (use
    `2px solid transparent`); card rings are drawn on the card via
    `:has(.card-link:focus-visible)`. `prefers-contrast: more` and
    `forced-colors` are token blocks on `:root:root` (to beat
    `#theme-tokens`); forced colors map `--accent` to `Highlight` and ring
    selected chips. Sticky bottom bars add `env(safe-area-inset-bottom)`.
  - Motion: with reduced motion things fade instead of moving. Hearth does
    its own; ours is the block at the end of application.css, rule by rule
    (`ReducedMotionTest` finds what's missing); never a global duration
    override. Infinite "live"
    pulses animate only `scale`/`opacity` on a pseudo-element
    (`.person-card.is-busy .person-avatar::after` `ring-pulse`,
    `.status-chip.status-in_progress::after` `live-ring`) and run only
    under `no-preference`; decorative loops are finite. Restart a class
    animation with `lib/restart_animation.js`, never an `offsetWidth`
    reflow. Don't turn on Turbo's `view-transition` meta (every morph
    would cross-fade).
  - Where board: `move-zone` is a `role="group"` with one stretched
    `move-zone-target` button under the chips (no buttons inside
    `role=button`); chips glide with a same-document view transition
    (`move_board#glide`, `html.is-moving-pets` unnames the root), the
    `is-moved` pop the fallback; saves time out after 15s
    (`AbortSignal.timeout`).
  - `photo_tag(attachment, size:, eager:, fetchpriority:)` writes
    width/height (`ApplicationHelper::PHOTO_SIZES`); the first photo at
    the top of a page loads eagerly, one `fetchpriority=high` per page.
  - `clipboard` has a `status` target (a visually hidden `role=status`
    beside the button) and falls back to `execCommand("copy")` on plain
    http, synchronously in the click.
  - Headers: Permissions-Policy and COOP `same-origin` via
    `config.action_dispatch.default_headers` (not
    `config.permissions_policy`, which sends Feature-Policy); CSP
    `base-uri 'none'`; the `tz`/`scheme` cookies are `secure` over https.
- **Two-factor must not be bypassable.** Hearth Auth's sessions controller
  skips the filters in `config.skip_before_password_sign_in` (here
  `set_current_context`) on a password sign-in: Devise enables params
  authentication for that action, so an early `current_user` call would sign
  the person in before the TOTP check. A new `ApplicationController` filter
  that calls `current_user` goes in that list; the others read `Current.user`.
- **Public forms never email an address without an account** (emailed
  sign-in links, password reset); only invitations, sent by signed-in
  members, go to new addresses. `test/integration/email_sign_in_test.rb`
  checks it.
- **Links in emails** come from `AppSettings.url_options` (APP_URL or the URL
  saved at setup), never from the request's Host header.
- **Never interpolate user text into HTML strings**; build markup with
  `tag`/`content_tag` or partials (task titles once reached turbo stream
  flashes unescaped).
- **A person shows one of three statuses**: Free to call (phone), Text only, Do not
  disturb (`ScheduleHelper::AVAILABILITY`, drawn by `reach_chip` /
  `availability_chip`, never by hand). A status set from the "I'm" chips
  on your own day (`StatusUpdate`, append-only, `PeopleController#set_status`,
  your own only) wins over work hours and events for 12 hours
  (`StatusUpdate::LASTS`); `member_statuses[:set]` carries it and
  `reachability(status)` picks it first. Tapping the lit chip again posts
`availability=clear`, a row that ends at once (back to the schedule). With none
  set, the chip the schedule gives you now (your event's or work's
  availability, else Free) is outlined (`is-auto`, dashed) and
  `.status-until` says where it comes from; `TasksController#index` passes
  `@status_now` (`member_statuses` for you alone). A day off is Free with "Day off"
  as the detail line. Where someone is: their current event or work
  block's place, unless their latest location report is newer than its
  start (`LocationReport#newer_than?`), so "I'm at" mid-shift moves them.
- Status colors: blue planned, amber in_progress, gray undone, green
  completed, set via `--status-*` custom properties in hearth.css.
  Availability reuses them: green free, amber text only, red (danger)
  do not disturb.
- The Schedule lives at `/tasks` (`?person=<id>` or `?person=family`).
  Every task action redirects back and the page morphs in place. The one
  turbo-stream response is the quick add's (`stay` + `person`): it
  replaces `tasks/_schedule_top` and `tasks/_schedule_lists` and the flash,
  so the box keeps focus and a phone keeps its keyboard up. The quick add
  form is `data-turbo-permanent` (id `quick-add-<person id>`), so the
  minute refresh and live morphs never close it or wipe what's typed.
  The schedule sets `turbo-cache-control: no-preview`: a cached preview
  followed by the morph render would add a second copy of the permanent form. A card's "now" is computed from the
  clock, so the dashboard and schedule refresh every minute
  (`auto-refresh` interval, counted from the last render, so a live refresh
  puts it off) and `ScheduleTickJob` (production, every
  minute) broadcasts refreshes when events start or end. `ReminderJob`
  (also every minute) sends reminders; see Notifications above.
- Per-user color arrives as inline `--user-color` / `--user-fg` on
  `.person-card`; accents use `color-mix(...)`, so don't hardcode hexes.

## Security model

- Open without sign-in, on purpose: `/up`; `/manifest.webmanifest`,
  `/service-worker.js`, `/h/:slug/manifest.webmanifest`; `/setup` (first
  run only, behind the setup code outside development); sign-in/out,
  emailed sign-in links and password reset (rate limited; no sign-up
  route); `/users/two_factor` (only with a pending password or link step);
  passkey sign-in;
  `/invitations/:token`; `/notifications/unsubscribe/:token`; `POST
  /push_subscriptions/renew` (authorized by the old endpoint). Everything
  else, `/h/:slug`, Action Cable and Active Storage included, needs sign-in.
- Sessions: `User#authenticatable_salt` adds `session_token` to the
  password salt, so `sign_out_everywhere!` (rotates it, clears the
  remember-me columns) ends every session and remembered device. Admin
  "Reset sign-in" (`reset_sign_in_security!`) calls it; a password change
  or reset forgets remembered devices (`after_update`), and the gem's
  account password controller re-remembers the current one. Changing email
  also cancels unused sign-in links. No idle
  timeout, by design (the wall tablet stays signed in; remember-me lasts
  30 days).
- Leaving a household ends its news: `Notifier` skips anyone who isn't a
  member, and leaving (or `sign_out_everywhere!`) closes their open live
  connections (`User#close_live_connections`), since a stream is only
  checked when a page subscribes.
- Rate limits are per IP (the two-step code per pending sign-in) and live
  in Solid Cache in production; there's no per-account lockout, by design.
- `admin` is app-wide: one family per server.
- Logs filter push keys and endpoints (`p256dh`, `auth`, `endpoint`) and
  calendar addresses (`url`) along with the usual secrets
  (`config/initializers/filter_parameter_logging.rb`).
- The one place the server fetches an address a person typed is calendar
  sync (`Ical::Fetch`): public addresses only, pinned after the check.
  `CalendarSyncJob` (production, every 15 minutes) re-syncs every feed
  whose owner is still in its household.
- Production (`config/environments/production.rb`): `FORCE_SSL` defaults
  to true (secure cookies, HSTS, `assume_ssl` behind kamal-proxy);
  `FORCE_SSL=false`, as `compose.yml` defaults to for plain LAN http, means
  non-secure cookies. `APP_URL` and/or `APP_HOSTS` turn on host
  authorization (`/up` excluded); without either, Host headers aren't
  checked. `SECRET_KEY_BASE` (or `storage/.secret_key_base`) must persist:
  it signs sessions, stream names and unsubscribe links and derives the
  encryption keys.
- Behind Cloudflare (or any proxy on a public address), `TRUSTED_PROXIES`
  lists its ranges and `config/deploy.yml` has kamal-proxy pass on
  `X-Forwarded-For`, so rate limits count the visitor; only a connection
  from those ranges is believed (`test/integration/client_ip_test.rb`).
- What a shared cache may keep: files in `public/` for an hour, digested
  files under `/assets/` for good, and never a missing one
  (`lib/middleware/asset_cache_headers.rb`). Pages and photos are `private`.

## Gotchas

- The color picker's swatches post `user[color]`; the custom hex box posts
  `user[custom_color]`, which wins when filled. Never give the box the name
  `color` again: as the later field it overrode the swatch, so picked
  colors silently didn't save.
- Photos (`User#avatar`, `Pet#photo`, `Location#photo`, Active Storage on
  the `:local` disk service under `storage/`) all go through
  `shared/_photo_picker`: cropped in a `<dialog>` (drag, pinch, zoom, arrow keys;
  round mask for faces, square for places), rendered at 256px (480 for
  places) and re-encoded in the browser by `photo_upload_controller.js`,
  which also strips EXIF/GPS. The profile form saves itself after a crop
  (`autosave`); the pet and location forms upload with the rest. Previews must be `data:` URLs: the CSP's img-src
  allows `data:` but not `blob:` (a blob preview silently shows nothing). There
  is no server-side image library, so no variants and analyzers are off;
  `SmallPhoto` only accepts JPEG/PNG/WebP (sniffed, not trusted) up to 2 MB.
  A photo's address is `/photos/<signed blob id>` (`PhotosController`): it
  needs sign-in, never changes for one photo, and is `private, immutable` for
  a year, so the browser asks once. Don't link `rails_blob_path` (its
  redirect expires, so the browser fetches again) or Rails's proxy routes
  (they answer `public`, for Cloudflare to keep; they're closed, like direct
  uploads, in `config/initializers/active_storage.rb`). `track_variants` is
  off, or every photo would look up variants there never are.

- Active Record encryption keys come from credentials if present, otherwise
  they're derived from `SECRET_KEY_BASE` (see `config/application.rb`). So
  `config/master.key` is optional; losing the storage volume's
  `.secret_key_base` makes encrypted settings and TOTP secrets unreadable
  (they read as blank rather than crashing).
- Dev mail goes to letter_opener (opens in browser); no SMTP needed locally.
- Live updates use Turbo Streams: pages subscribe with
  `turbo_stream_from household, :members` (cards) and
  `turbo_stream_from current_user, :notifications`. Stream names are signed,
  Action Cable refuses anonymous connections, and a subscription is only
  accepted for one of the connected person's households or their own
  notifications (`ApplicationCable::StreamAuthorization`, prepended to
  `Turbo::StreamsChannel` in `config/initializers/turbo_streams.rb`): a new
  stream needs adding to its allow-list. Broadcasts render
  synchronously and never raise into the request: in `after_commit`, except
  person cards, which every request collects (`ApplicationController`'s
  `batch_card_broadcasts`) and sends once per person when it ends, even if
  it raised after saving. Code outside a request that saves several things
  can wrap them in `Household.batching_cards { }` too.
- Pet, location and feeding changes call `Household#broadcast_refresh`
  (a debounced Turbo refresh on `[household, :members]`); pages that show
  them render `shared/_live`, which subscribes and morphs. Person cards still
  get targeted replaces.
- A morph resets every form field to what the server rendered, even the
  focused one (Turbo dropped `ignoreActiveValue`: hotwired/turbo#1199).
  `keep_draft_controller.js`, on `<body>` in `layouts/application`, skips
  any field with unsaved edits, so new fields need nothing; sending the
  form settles them, so what the server renders after a save shows.
- Every request runs on the household's clock: `households.time_zone`
  (Rails zone name, set by an admin on the household page), applied by
  `ApplicationController#use_household_time_zone` with `Time.use_zone`;
  the wall uses its slug's household. Work hours, "today", "fed today"
  and every time shown follow it. Until it's set, the browser's own zone
  (the `tz` cookie from `application.js`) is used, then UTC.
- Every notification rides the `[user, :notifications]` stream (in-page
  toast) and Web Push (devices the person turned it on for), both through
  `Notifier`. A push only reaches a device that subscribed over https.
- Passkeys, clipboard and notifications require a secure context; on LAN
  http the UI hides passkeys and falls back to passwords. Passkeys are bound
  to the hostname they were created on.
- SQLite + one container: run a single app instance.
- JS controllers are registered by hand in
  `app/javascript/controllers/index.js` (esbuild, no import map). Ones only
  a page or two use go in `app/javascript/bundles/` and the list in
  `controllers/lazy.js`, which fetches a bundle when a page first has one of
  its controllers; a page that will need one says so with
  `content_for :head, script_preload_tag("board")` (`AssetsHelper`).
  `npm run build` writes no source maps; `bin/dev` does.
- CSS has no build step; edit `app/assets/stylesheets/*.css` directly.
  propshaft fingerprints them at serve time.

## Testing

```sh
bin/rails test              # the whole suite (about 450 runs), with the Ruby in .ruby-version
bin/ci                      # rubocop, bundler-audit, npm audit, brakeman, tests, seeds
docker compose up --build   # smoke: setup page on localhost:3000, code in the logs
```

`test/integration/page_cost_test.rb` holds each main page to a number of
queries that doesn't grow with the family or its history.

Tests live in `test/models`, `test/integration`, `test/channels` (stream
authorization), `test/jobs`, `test/mailers` and `test/lib` (web push, ical). Helpers in
`test_helper.rb`: `push_keys` (a browser's `p256dh`/`auth`, every test);
`FakePushService` (push HTTP, through `PushSubscription.transport`); and
for integration tests `card(user)` (the selector for someone's person
card) and `dom_id`. `HearthAuth::Test::IntegrationHelpers` adds
`new_authenticator` (the gem's `FakeAuthenticator`, a software passkey that
signs real WebAuthn responses), `register_passkey` and
`sign_in_with_passkey`. The setup code in tests is `HearthAuth::SetupCode.code`.
`test/integration/backup_test.rb` runs without transactions (a restore
replaces the whole database): it wipes the tables to stand in for a fresh
server and resets the fixture cache in teardown so the next test reloads
them. It fakes "another server" with
`ActiveRecord::Encryption.with_encryption_context(key_provider:)`.