// Choosing and cropping a photo (controllers/lazy.js).
import PhotoUploadController from "../controllers/photo_upload_controller"

export function register(application) {
  application.register("photo-upload", PhotoUploadController)
}
