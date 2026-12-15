# frozen_string_literal: true

# Derived from uts/rest/integration/auth.md in ably/specification.
#
# Spec points: RSA4, RSA8, RSC10

require 'uts/uts_helper'
require 'base64'
require 'json'
require 'openssl'

# UTS SPEC ERROR: every client here comes from the server package, which declares the
# server side, and Ably refuses a declared server on a token without an
# x-ably-clientType claim with 40167. Each JWT therefore carries the claim
# (client_type: UTS::SDK_CLIENT_TYPE). The native-token tests can't carry it; they pass
# only because channel status doesn't check it. Raised as ably/specification#617.
RSpec.describe 'UTS rest/integration/auth' do
  def extract_key_name(key_str)
    key_str.split(':').first
  end

  def extract_key_secret(key_str)
    key_str.split(':').last
  end

  let(:api_key) { sandbox.key_str }

  # UTS: rest/integration/RSA4/basic-auth-key-0
  it 'RSA4 - Basic auth with API key' do
    channel_name = "test-RSA4-#{random_id}"
    client = sandbox_rest_client(api_key, use_binary_protocol: false)

    result = client.request(:get, "/channels/#{channel_name}")

    expect(result.status_code).to be >= 200
    expect(result.status_code).to be < 300
  end

  # UTS: rest/integration/RSA8/token-auth-jwt-0
  it 'RSA8 - Token auth with JWT' do
    jwt = generate_jwt(key_name: extract_key_name(api_key), key_secret: extract_key_secret(api_key),
                       client_type: UTS::SDK_CLIENT_TYPE, ttl: 3_600_000)

    channel_name = "test-RSA8-jwt-#{random_id}"
    client = sandbox_rest_client(token: jwt, use_binary_protocol: false)

    result = client.request(:get, "/channels/#{channel_name}")

    expect(result.status_code).to be >= 200
    expect(result.status_code).to be < 300
  end

  # UTS: rest/integration/RSA8/token-auth-native-1
  it 'RSA8 - Token auth with native token' do
    key_client = sandbox_rest_client(api_key, use_binary_protocol: false)

    token_details = key_client.auth.request_token

    channel_name = "test-RSA8-native-#{random_id}"
    token_client = sandbox_rest_client(token: token_details.token, use_binary_protocol: false)

    result = token_client.request(:get, "/channels/#{channel_name}")

    expect(token_details.token).to be_a(String)
    expect(token_details.token.length).to be > 0
    expect(token_details.expires).to be > Time.now
    expect(result.status_code).to be >= 200
    expect(result.status_code).to be < 300
  end

  # UTS: rest/integration/RSA8/auth-callback-token-request-2
  it 'RSA8 - authCallback with TokenRequest' do
    token_request_client = sandbox_rest_client(api_key, use_binary_protocol: false)

    auth_callback = ->(params) { token_request_client.auth.create_token_request(params) }

    channel_name = "test-RSA8-callback-#{random_id}"
    client = sandbox_rest_client(auth_callback: auth_callback, use_binary_protocol: false)

    result = client.request(:get, "/channels/#{channel_name}")

    expect(result.status_code).to be >= 200
    expect(result.status_code).to be < 300
  end

  # UTS: rest/integration/RSA8/auth-callback-jwt-3
  it 'RSA8 - authCallback with JWT' do
    auth_callback = lambda do |params|
      generate_jwt(
        key_name: extract_key_name(api_key),
        key_secret: extract_key_secret(api_key),
        client_type: UTS::SDK_CLIENT_TYPE,
        client_id: params[:client_id],
        # Ruby's TokenParams#ttl is in seconds; generate_jwt takes milliseconds.
        ttl: params[:ttl] ? params[:ttl] * 1000 : 3_600_000
      )
    end

    channel_name = "test-RSA8-jwt-callback-#{random_id}"
    client = sandbox_rest_client(auth_callback: auth_callback, use_binary_protocol: false)

    result = client.request(:get, "/channels/#{channel_name}")

    expect(result.status_code).to be >= 200
    expect(result.status_code).to be < 300
  end

  # UTS: rest/integration/RSA4/invalid-credentials-rejected-1
  it 'RSA4 - Invalid credentials rejected' do
    channel_name = "test-RSA4-invalid-#{random_id}"

    invalid_key = "#{sandbox.app_id}.invalidKey:invalidSecret"
    client = sandbox_rest_client(invalid_key, use_binary_protocol: false)

    result = client.request(:get, "/channels/#{channel_name}")
    expect(result.status_code).to eq(401)
    expect(result.error_code).to eq(40400)
  end

  # UTS: rest/integration/RSC10/token-renewal-expired-jwt-0
  it 'RSC10 - Token renewal with expired JWT' do
    callback_count = 0

    auth_callback = lambda do |_params|
      callback_count += 1
      if callback_count == 1
        generate_jwt(key_name: extract_key_name(api_key), key_secret: extract_key_secret(api_key), client_type: UTS::SDK_CLIENT_TYPE,
                     # iat backdated past exp: a negative lifetime is refused with
                     # 400/40003, which is not a token error and doesn't trigger renewal
                     expires_at: Time.now - 5, issued_at: Time.now - 3600)
      else
        generate_jwt(key_name: extract_key_name(api_key), key_secret: extract_key_secret(api_key), client_type: UTS::SDK_CLIENT_TYPE,
                     ttl: 3_600_000)
      end
    end

    channel_name = "test-RSC10-renewal-#{random_id}"
    client = sandbox_rest_client(auth_callback: auth_callback, use_binary_protocol: false)

    result = client.request(:get, "/channels/#{channel_name}")

    expect(result.status_code).to be >= 200
    expect(result.status_code).to be < 300
    expect(callback_count).to eq(2)
  end

  # UTS: rest/integration/RSA8/capability-restriction-4
  it 'RSA8 - Capability restriction' do
    allowed_channel = "test-RSA8-cap-allowed-#{random_id}"
    denied_channel = "test-RSA8-cap-denied-#{random_id}"

    jwt = generate_jwt(
      key_name: extract_key_name(api_key),
      key_secret: extract_key_secret(api_key),
      client_type: UTS::SDK_CLIENT_TYPE,
      capability: "{\"#{allowed_channel}\":[\"publish\",\"subscribe\"]}",
      ttl: 3_600_000
    )

    client = sandbox_rest_client(token: jwt, use_binary_protocol: false)

    client.channels.get(allowed_channel).publish('test', 'hello')

    expect { client.channels.get(denied_channel).publish('test', 'hello') }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40160)
      expect(error.status).to eq(401)
    }
  end
end
