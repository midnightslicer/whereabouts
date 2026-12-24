// The wall: fitting the board to its screen and keeping it from burning in
// (controllers/lazy.js).
import WallDriftController from "../controllers/wall_drift_controller"
import WallFitController from "../controllers/wall_fit_controller"

export function register(application) {
  application.register("wall-drift", WallDriftController)
  application.register("wall-fit", WallFitController)
}
