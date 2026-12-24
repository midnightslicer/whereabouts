# Photos (faces, pets, the house) are for the family: Active Storage's own
# routes, which Rails leaves open to anyone holding a signed link, need a
# signed-in person too. Links are only ever rendered on signed-in pages.
# Pages show photos through PhotosController, which the browser may cache;
# Rails's proxy routes mark what they send as public, so a CDN would keep a
# photo and hand it to anyone: those are closed.
# Photos arrive with the forms that own them, so the direct-upload endpoint,
# which would let anyone store files here, is closed.
Rails.application.config.to_prepare do
  ActiveStorage::BaseController.before_action :authenticate_user!
  ActiveStorage::DirectUploadsController.before_action { head :forbidden }
  [ ActiveStorage::Blobs::ProxyController, ActiveStorage::Representations::ProxyController ].each do |proxy|
    proxy.before_action { head :not_found }
  end
end
