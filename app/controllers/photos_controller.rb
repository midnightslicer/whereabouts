# GET /photos/:signed_id: a face, pet or place (photo_tag), for people who
# are signed in; the signed id is only ever printed on pages that may show
# it. Rails's own route redirects to a link that changes every five minutes,
# so the browser would fetch every photo again and again. Here a photo's
# address is its own for good (a new photo is a new blob), so the browser
# keeps it for a year without asking. Private: Cloudflare and other shared
# caches never keep it.
#
# Not an ApplicationController: a page asks for dozens of these, and none
# needs a household, a clock or the first-run gate.
class PhotosController < ActionController::Base
  before_action :authenticate_user!

  def show
    blob = ActiveStorage::Blob.find_signed(params[:signed_id])
    return missing unless blob&.content_type.in?(SmallPhoto::TYPES)

    expires_in 1.year, public: false, immutable: true
    return unless stale?(etag: blob.key)

    send_data blob.download, type: blob.content_type, disposition: :inline
  rescue ActiveStorage::FileNotFoundError # a backup restored without it
    missing
  end

  private

  def missing
    no_store
    head :not_found
  end
end
