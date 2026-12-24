// Register every Stimulus controller here (esbuild bundles this file; there
// is no import map, so new controllers must be added by hand). Ones only a
// page or two use go in app/javascript/bundles instead (see lazy.js).

import { application } from "./application"

// Not a controller: aria-invalid follows :user-invalid on every form
// (delegated from document).
import "../lib/validity"

import AutoRefreshController from "./auto_refresh_controller"
application.register("auto-refresh", AutoRefreshController)

import AutosubmitController from "./autosubmit_controller"
application.register("autosubmit", AutosubmitController)

import CelebrateController from "./celebrate_controller"
application.register("celebrate", CelebrateController)

import KeepDraftController from "./keep_draft_controller"
application.register("keep-draft", KeepDraftController)

import MenuController from "./menu_controller"
application.register("menu", MenuController)

import PushNudgeController from "./push_nudge_controller"
application.register("push-nudge", PushNudgeController)

import PushSyncController from "./push_sync_controller"
application.register("push-sync", PushSyncController)

import ToastController from "./toast_controller"
application.register("toast", ToastController)

import QuickAddController from "./quick_add_controller"
application.register("quick-add", QuickAddController)

import WorkWeekController from "./work_week_controller"
application.register("work-week", WorkWeekController)

import PickerController from "./picker_controller"
application.register("picker", PickerController)

import TabBarController from "./tab_bar_controller"
application.register("tab-bar", TabBarController)

import ChangelogController from "./changelog_controller"
application.register("changelog", ChangelogController)

import { registerLazily } from "./lazy"
registerLazily(application)
