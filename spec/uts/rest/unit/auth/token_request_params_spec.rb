# frozen_string_literal: true

# Derived from uts/rest/unit/auth/token_request_params.md in ably/specification.
#
# Spec points: RSA5, RSA6, RSA9

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/auth/token_request_params' do
  # createTokenRequest() signs locally and makes no request. The specification installs no
  # mock; this one keeps the client off the network all the same.
  def offline_mock
    UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(500, { 'error' => { 'code' => 50000, 'statusCode' => 500, 'message' => 'unexpected request' } }) }
    )
  end

  # UTS: rest/unit/RSA5/ttl-null-when-unspecified-0
  it 'RSA5 - TTL is null when not specified',
     deviation: 'TokenRequest#ttl raises KeyError when the ttl is omitted' do
    client = rest_client(offline_mock, key: 'appId.keyId:keySecret')

    token_request = client.auth.create_token_request

    expect(token_request.ttl).to be_nil
  end

  # UTS: rest/unit/RSA5b/explicit-ttl-preserved-0
  it 'RSA5b - Explicit TTL is preserved' do
    client = rest_client(offline_mock, key: 'appId.keyId:keySecret')

    # DEVIATION: ably-ruby's TokenParams#ttl and TokenRequest#ttl are in seconds, so the
    # specification's 7200000 ms is 7200 here.
    token_request = client.auth.create_token_request(ttl: 7200)

    expect(token_request.ttl).to eq(7200)
  end

  # UTS: rest/unit/RSA5c/ttl-from-default-params-0
  it 'RSA5c - TTL from defaultTokenParams is used',
     deviation: 'create_token_request ignores defaultTokenParams' do
    # DEVIATION: TTL in seconds; the specification's 1800000 ms is 1800 here.
    client = rest_client(offline_mock, key: 'appId.keyId:keySecret', default_token_params: { ttl: 1800 })

    token_request = client.auth.create_token_request

    expect(token_request.ttl).to eq(1800)
  end

  # UTS: rest/unit/RSA5d/explicit-ttl-overrides-default-0
  it 'RSA5d - Explicit TTL overrides defaultTokenParams' do
    # DEVIATION: TTL in seconds; the specification's 1800000 and 600000 ms are 1800 and 600 here.
    client = rest_client(offline_mock, key: 'appId.keyId:keySecret', default_token_params: { ttl: 1800 })

    token_request = client.auth.create_token_request(ttl: 600)

    expect(token_request.ttl).to eq(600)
  end

  # UTS: rest/unit/RSA6/capability-null-when-unspecified-0
  it 'RSA6 - Capability is null when not specified',
     deviation: 'TokenRequest#capability raises InvalidTokenRequest when the capability is omitted' do
    client = rest_client(offline_mock, key: 'appId.keyId:keySecret')

    token_request = client.auth.create_token_request

    expect(token_request.capability).to be_nil
  end

  # UTS: rest/unit/RSA6b/explicit-capability-preserved-0
  it 'RSA6b - Explicit capability is preserved' do
    client = rest_client(offline_mock, key: 'appId.keyId:keySecret')

    token_request = client.auth.create_token_request(capability: '{"channel-a":["publish","subscribe"]}')

    # DEVIATION: TE3 has TokenRequest#capability a JSON string; ably-ruby's accessor
    # returns it parsed, as a Hash.
    expect(token_request.capability).to eq(JSON.parse('{"channel-a":["publish","subscribe"]}'))
  end

  # UTS: rest/unit/RSA6c/capability-from-default-params-0
  it 'RSA6c - Capability from defaultTokenParams is used',
     deviation: 'create_token_request ignores defaultTokenParams' do
    client = rest_client(offline_mock, key: 'appId.keyId:keySecret',
                                       default_token_params: { capability: '{"*":["subscribe"]}' })

    token_request = client.auth.create_token_request

    # DEVIATION: TokenRequest#capability returns a Hash, not the JSON string.
    expect(token_request.capability).to eq(JSON.parse('{"*":["subscribe"]}'))
  end

  # UTS: rest/unit/RSA6d/explicit-capability-overrides-default-0
  it 'RSA6d - Explicit capability overrides defaultTokenParams' do
    client = rest_client(offline_mock, key: 'appId.keyId:keySecret',
                                       default_token_params: { capability: '{"*":["subscribe"]}' })

    token_request = client.auth.create_token_request(capability: '{"channel-x":["publish"]}')

    # DEVIATION: TokenRequest#capability returns a Hash, not the JSON string.
    expect(token_request.capability).to eq(JSON.parse('{"channel-x":["publish"]}'))
  end
end
