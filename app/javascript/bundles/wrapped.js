// Whereabouts Wrapped and its popup on the home page (controllers/lazy.js).
import WrappedController from "../controllers/wrapped_controller"
import WrappedPopupController from "../controllers/wrapped_popup_controller"

export function register(application) {
  application.register("wrapped", WrappedController)
  application.register("wrapped-popup", WrappedPopupController)
}
