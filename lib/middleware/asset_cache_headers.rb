# Cache headers for /assets, in front of ActionDispatch::Static. A file whose
# name carries its digest never changes, so browsers and Cloudflare keep it for
# a year without asking. Anything that isn't there (a page from the last
# version asking for its stylesheet halfway through a deploy) is never kept, or
# Cloudflare would go on saying it's missing after it's back.
class AssetCacheHeaders
  # Propshaft's names: application-4b3bd749.css, or, digested by a bundler,
  # chunk-ABC12345.digested.js.
  DIGESTED = %r{\A/assets/.+-(?:\h{8,}|[0-9a-zA-Z]{7,128}\.digested)\.[^/]+\z}
  KEEP = "public, max-age=31536000, immutable".freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    status, headers, body = @app.call(env)
    path = env["PATH_INFO"].to_s
    if path.start_with?("/assets/")
      if [ 200, 206, 304 ].exclude?(status)
        headers["cache-control"] = "no-store"
      elsif DIGESTED.match?(path)
        headers["cache-control"] = KEEP
      end
    end
    [ status, headers, body ]
  end
end
