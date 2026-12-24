require "test_helper"
require Rails.root.join("lib/middleware/asset_cache_headers")

class AssetCacheHeadersTest < ActiveSupport::TestCase
  PUBLIC_FILE = "public, max-age=3600, stale-while-revalidate=86400".freeze

  test "a file with its digest in the name is kept for good" do
    %w[/assets/application-4b3bd749.css /assets/chunk-YX7F2HNK.digested.js].each do |path|
      [ 200, 206, 304 ].each { |status| assert_equal "public, max-age=31536000, immutable", cache_control(path, status) }
    end
  end

  test "a missing one is never kept" do
    assert_equal "no-store", cache_control("/assets/application-4b3bd749.css", 404)
    assert_equal "no-store", cache_control("/assets/nothing.css", 500)
  end

  test "everything else keeps its own headers" do
    %w[/icon.png /assets/plain.css /pets].each { |path| assert_equal PUBLIC_FILE, cache_control(path, 200) }
    assert_equal PUBLIC_FILE, cache_control("/nothing", 404)
  end

  private

  def cache_control(path, status)
    app = AssetCacheHeaders.new(->(_env) { [ status, { "cache-control" => PUBLIC_FILE }, [] ] })
    app.call("PATH_INFO" => path)[1]["cache-control"]
  end
end
