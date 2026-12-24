// The Where board: moving pets between places (controllers/lazy.js).
import MoveBoardController from "../controllers/move_board_controller"

export function register(application) {
  application.register("move-board", MoveBoardController)
}
