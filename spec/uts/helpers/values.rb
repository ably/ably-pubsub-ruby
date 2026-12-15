# frozen_string_literal: true

require 'base64'
require 'json'
require 'openssl'

module UTS
  module Helpers
    # The specifications' +encode_uri_component(value)+, as JavaScript's
    # encodeURIComponent: everything but A-Z a-z 0-9 - _ . ! ~ * ' ( ) is percent-encoded.
    def encode_uri_component(value)
      value.to_s.b.gsub(/[^A-Za-z0-9\-_.!~*'()]/) { |char| format('%%%02X', char.ord) }
    end

    # The specifications' +now()+: the current time in milliseconds since the epoch.
    def now_ms
      as_ms(Time.now)
    end

    # A Time as milliseconds since the epoch, for comparing with the specifications'
    # millisecond timestamps.
    def as_ms(time)
      (time.to_f * 1000).round
    end

    # The Authorization header for a token. RSA3b lets the token be Base64-encoded, and
    # ably-ruby always encodes it (Auth#token_auth_header), so where a specification
    # asserts +"Bearer " + token+ the derived test asserts this. See deviations.md.
    def bearer(token)
      "Bearer #{Base64.strict_encode64(token)}"
    end

    # The messages in a JSON publish request's body. ably-ruby sends a single message as an
    # object rather than an array of one, which the specifications' notes allow.
    def published_messages(request)
      body = JSON.parse(request.body)
      body.kind_of?(Hash) ? [body] : body
    end

    # An Ably JWT signed with a key, for the specifications that ask a library to sign
    # one: HS256, with the key name as +kid+. +ttl+ is in milliseconds. +issued_at+
    # defaults to now, moved back to a second before +exp+ when that is earlier, since
    # Ably refuses a JWT whose lifetime is negative. +client_type+ sets the
    # +x-ably-clientType+ claim: a client declaring the server side, as every client of
    # the server package does, is refused on any token without it (40167).
    def generate_jwt(key_name:, key_secret:, ttl: nil, client_id: nil, capability: nil, expires_at: nil,
                     issued_at: nil, client_type: nil)
      expires = expires_at ? expires_at.to_i : Time.now.to_i + ((ttl || 3_600_000) / 1000)
      iat = issued_at ? issued_at.to_i : [Time.now.to_i, expires - 1].min
      header = { 'typ' => 'JWT', 'alg' => 'HS256', 'kid' => key_name }
      claims = { 'iat' => iat, 'exp' => expires }
      claims['x-ably-capability'] = capability if capability
      claims['x-ably-clientId'] = client_id if client_id
      claims['x-ably-clientType'] = client_type if client_type
      signing_input = [header, claims].map { |part| Base64.urlsafe_encode64(part.to_json, padding: false) }.join('.')
      signature = OpenSSL::HMAC.digest('SHA256', key_secret, signing_input)
      "#{signing_input}.#{Base64.urlsafe_encode64(signature, padding: false)}"
    end
  end
end
