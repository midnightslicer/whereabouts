require "test_helper"

# Whose address the rate limits count, with Cloudflare in front and without.
# kamal-proxy adds the address that connected to it at the end of
# X-Forwarded-For (forward_headers in config/deploy.yml); Rails then believes
# only the ranges in TRUSTED_PROXIES.
class ClientIpTest < ActiveSupport::TestCase
  VISITOR = "203.0.113.7".freeze
  CLOUDFLARE = "172.68.10.20".freeze
  KAMAL_PROXY = "172.18.0.2".freeze

  # The list as deployed, and the setting production.rb makes from it.
  RANGES = Rails.root.join("config/deploy.yml").read[/^\s+TRUSTED_PROXIES: "([^"]+)"/, 1].split(",")
  TRUSTED = ActionDispatch::RemoteIp::TRUSTED_PROXIES + RANGES.map { |range| IPAddr.new(range) }

  test "through Cloudflare it's the visitor, not Cloudflare" do
    assert_equal VISITOR, remote_ip("#{VISITOR}, #{CLOUDFLARE}")
    assert_equal "2001:db8::7", remote_ip("2001:db8::7, 2606:4700::1")
  end

  test "a visitor through Cloudflare can't pass for someone else" do
    assert_equal VISITOR, remote_ip("198.51.100.9, #{VISITOR}, #{CLOUDFLARE}")
  end

  test "someone who goes straight to the server can't either" do
    assert_equal VISITOR, remote_ip("198.51.100.9, #{VISITOR}")
    assert_equal VISITOR, remote_ip("198.51.100.9, #{CLOUDFLARE}, #{VISITOR}"), "nor by naming Cloudflare"
  end

  test "without Cloudflare it's the visitor still" do
    assert_equal VISITOR, remote_ip(VISITOR)
  end

  test "the deployed proxy passes the header on" do
    assert_match(/^  forward_headers: true$/, Rails.root.join("config/deploy.yml").read)
  end

  private

  def remote_ip(forwarded_for)
    seen = nil
    app = ActionDispatch::RemoteIp.new(->(env) { seen = ActionDispatch::Request.new(env).remote_ip; [ 200, {}, [] ] }, true, TRUSTED)
    app.call(Rack::MockRequest.env_for("/", "REMOTE_ADDR" => KAMAL_PROXY, "HTTP_X_FORWARDED_FOR" => forwarded_for))
    seen
  end
end
