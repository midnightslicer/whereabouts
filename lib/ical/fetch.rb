require "ipaddr"
require "net/http"
require "socket"

module Ical
  # Gets a calendar feed: the secret address Google, Proton, Apple, Outlook
  # or Nextcloud give out. The address is something a person pasted, and
  # the server fetches it, so:
  #
  # - http(s) only (webcal:// is https), no user:password@ in it;
  # - the host is resolved once, every address it has must be public, and
  #   the connection is pinned to the one checked (no DNS rebinding in
  #   between). `allow_private` (CALENDAR_ALLOW_PRIVATE_HOSTS=true) lets a
  #   home server reach a calendar on its own network;
  # - a few redirects at most, each checked the same way; timeouts; at most
  #   MAX_BYTES read.
  #
  # Errors are Ical::Error with a message fit to show its owner, naming only
  # the host: the full address is a secret (it's anyone's key to the
  # calendar), so it never goes in a message or a log.
  module Fetch
    MAX_BYTES = 5 * 1024 * 1024
    TIMEOUT = 10
    REDIRECTS = 3
    # Not the public internet, beyond what IPAddr's private?, loopback? and
    # link_local? cover: shared address space (carrier-grade NAT, RFC
    # 6598), multicast and reserved IPv4 (224/3), IPv6 multicast and
    # unique local.
    NOT_PUBLIC = %w[100.64.0.0/10 224.0.0.0/3 ff00::/8 fc00::/7].map { |range| IPAddr.new(range) }.freeze

    class << self
      attr_writer :allow_private
      # Tests: a callable (url) -> body that stands in for the network.
      attr_accessor :transport

      def allow_private
        @allow_private.nil? ? ENV["CALENDAR_ALLOW_PRIVATE_HOSTS"] == "true" : @allow_private
      end
    end

    module_function

    # "webcal://…" and stray spaces as people paste them -> an https URL,
    # or nil if it isn't one this can fetch.
    def normalize(url)
      url = url.to_s.strip.sub(/\Awebcals?:\/\//i, "https://")
      uri = URI.parse(url)
      return unless uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil?

      uri.to_s
    rescue URI::InvalidURIError
      nil
    end

    def get(url)
      uri = URI.parse(normalize(url) || raise(Error, "That doesn't look like a calendar link."))
      return transport.call(uri.to_s) if transport

      (REDIRECTS + 1).times do
        response, body = request(uri)
        case response
        when Net::HTTPSuccess
          return body
        when Net::HTTPRedirection
          location = response["location"] or raise Error, "#{uri.host} sent the calendar somewhere without saying where."
          uri = URI.parse(normalize(URI.join(uri, location).to_s) || raise(Error, "#{uri.host} sent the calendar somewhere this can't follow."))
        when Net::HTTPUnauthorized, Net::HTTPForbidden, Net::HTTPNotFound, Net::HTTPGone
          raise Error, "#{uri.host} says that calendar link doesn't work, or no longer does. Copy a fresh one from your calendar's settings."
        else
          raise Error, "#{uri.host} didn't send the calendar (it answered #{response.code})."
        end
      end
      raise Error, "#{uri.host} kept redirecting."
    rescue URI::InvalidURIError
      raise Error, "That doesn't look like a calendar link."
    end

    def request(uri)
      address = public_address(uri.host, uri.port)
      http = Net::HTTP.new(uri.host, uri.port)
      http.ipaddr = address
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = http.read_timeout = http.write_timeout = http.ssl_timeout = TIMEOUT
      request = Net::HTTP::Get.new(uri, "Accept" => "text/calendar, */*;q=0.5", "User-Agent" => "Whereabouts calendar sync")
      body = +""
      response = http.start do
        http.request(request) do |answer|
          next unless answer.is_a?(Net::HTTPSuccess)

          answer.read_body do |chunk|
            body << chunk
            raise Error, "That calendar is too big (over #{MAX_BYTES / 1024 / 1024} MB)." if body.bytesize > MAX_BYTES
          end
        end
      end
      [ response, body ]
    rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, IO::TimeoutError
      raise Error, "#{uri.host} took too long to answer."
    rescue OpenSSL::SSL::SSLError
      raise Error, "Couldn't make a secure connection to #{uri.host}."
    rescue SocketError, SystemCallError, IOError, EOFError, Net::HTTPBadResponse, Zlib::Error
      raise Error, "Couldn't reach #{uri.host}."
    end

    # The address to connect to, if every address the host has is public.
    def public_address(host, port)
      addresses = Addrinfo.getaddrinfo(host, port, nil, :STREAM, nil, 0, timeout: TIMEOUT).map(&:ip_address).uniq
      raise Error, "Couldn't find #{host}." if addresses.empty?
      unless allow_private || addresses.all? { |address| public?(address) }
        raise Error, "#{host} is on a private network, which this server won't fetch from."
      end

      addresses.first
    rescue Socket::ResolutionError, SocketError, IO::TimeoutError
      raise Error, "Couldn't find #{host}."
    end

    def public?(address)
      ip = IPAddr.new(address)
      ip = ip.native if ip.ipv4_mapped?
      !(ip.private? || ip.loopback? || ip.link_local? || ip.to_i.zero? ||
        NOT_PUBLIC.any? { |range| range.family == ip.family && range.include?(ip) })
    rescue IPAddr::InvalidAddressError
      false
    end
  end
end
