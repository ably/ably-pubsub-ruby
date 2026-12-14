# frozen_string_literal: true

# Derived from uts/rest/unit/auth/auth_callback.md in ably/specification.
#
# Spec points: RSA8c, RSA8d

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/auth/auth_callback' do
  # UTS: rest/unit/RSA8d/callback-invoked-for-auth-0
  it 'RSA8d - authCallback invoked for authentication' do
    callback_invoked = false
    callback_params = nil
    captured_requests = []

    auth_callback = lambda do |params|
      callback_invoked = true
      callback_params = params
      Ably::Models::TokenDetails.new(token: 'callback-token', expires: now_ms + 3_600_000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channelId' => 'test' })
      end
    )
    client = rest_client(mock_http, auth_callback: auth_callback)

    client.request(:get, '/channels/test')

    expect(callback_invoked).to be(true)

    expect(captured_requests.length).to eq(1)
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(captured_requests[0].headers['Authorization']).to eq(bearer('callback-token'))
  end

  # UTS: rest/unit/RSA8d/callback-returns-jwt-1
  it 'RSA8d - authCallback returning JWT string' do
    captured_requests = []
    jwt = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.test-jwt-payload'

    auth_callback = ->(_params) { jwt }

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channelId' => 'test' })
      end
    )
    client = rest_client(mock_http, auth_callback: auth_callback)

    client.request(:get, '/channels/test')

    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(captured_requests[0].headers['Authorization']).to eq(bearer(jwt))
  end

  # UTS: rest/unit/RSA8d/callback-returns-token-request-2
  it 'RSA8d - authCallback returning TokenRequest' do
    captured_requests = []

    auth_callback = lambda do |_params|
      Ably::Models::TokenRequest.new(
        keyName: 'app.key',
        ttl: 3_600_000,
        timestamp: now_ms,
        nonce: 'unique-nonce',
        mac: 'computed-mac'
      )
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.path.match?(%r{/keys/.*/requestToken})
          req.respond_with(200, { 'token' => 'exchanged-token', 'expires' => now_ms + 3_600_000 })
        else
          req.respond_with(200, { 'channelId' => 'test' })
        end
      end
    )
    client = rest_client(mock_http, auth_callback: auth_callback)

    client.request(:get, '/channels/test')

    expect(captured_requests.length).to eq(2)

    first_request = captured_requests[0]
    expect(first_request.method).to eq('POST')
    expect(first_request.path).to match(%r{/keys/.*/requestToken})

    second_request = captured_requests[1]
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(second_request.headers['Authorization']).to eq(bearer('exchanged-token'))
  end

  # UTS: rest/unit/RSA8d/callback-receives-token-params-3
  it 'RSA8d - authCallback receives TokenParams' do
    received_params = nil

    auth_callback = lambda do |params|
      received_params = params
      Ably::Models::TokenDetails.new(token: 'test-token', expires: now_ms + 3_600_000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, { 'channelId' => 'test' }) }
    )
    client = rest_client(mock_http, auth_callback: auth_callback)

    # DEVIATION: ably-ruby's TokenParams#ttl is in seconds, so the specification's
    # 7200000 ms is 7200 here.
    client.auth.authorize(
      client_id: 'requested-client-id',
      ttl: 7200,
      capability: { 'channel1' => ['publish'] }
    )

    expect(received_params[:client_id]).to eq('requested-client-id')
    expect(received_params[:ttl]).to eq(7200)
    expect(received_params[:capability]).to eq({ 'channel1' => ['publish'] })
  end

  # UTS: rest/unit/RSA8c/authurl-invoked-for-auth-0
  it 'RSA8c - authUrl invoked for authentication',
     deviation: 'a JSON TokenDetails from an authUrl without "issued" is read as a TokenRequest' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.host == 'auth.example.com'
          req.respond_with(200, { 'token' => 'authurl-token', 'expires' => now_ms + 3_600_000 })
        else
          req.respond_with(200, { 'channelId' => 'test' })
        end
      end
    )
    client = rest_client(mock_http, auth_url: 'https://auth.example.com/token')

    client.request(:get, '/channels/test')

    auth_request = captured_requests[0]
    expect(auth_request.url.host).to eq('auth.example.com')
    expect(auth_request.url.path).to eq('/token')
    expect(auth_request.method).to eq('GET')

    api_request = captured_requests[1]
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(api_request.headers['Authorization']).to eq(bearer('authurl-token'))
  end

  # UTS: rest/unit/RSA8c/authurl-post-method-1
  it 'RSA8c - authUrl with POST method',
     deviation: 'a JSON TokenDetails from an authUrl without "issued" is read as a TokenRequest' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.host == 'auth.example.com'
          req.respond_with(200, { 'token' => 'authurl-token', 'expires' => now_ms + 3_600_000 })
        else
          req.respond_with(200, { 'channelId' => 'test' })
        end
      end
    )
    client = rest_client(mock_http, auth_url: 'https://auth.example.com/token', auth_method: :post)

    client.request(:get, '/channels/test')

    auth_request = captured_requests[0]
    expect(auth_request.method).to eq('POST')
  end

  # UTS: rest/unit/RSA8c/authurl-custom-headers-2
  it 'RSA8c - authUrl with custom headers',
     deviation: 'a JSON TokenDetails from an authUrl without "issued" is read as a TokenRequest' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.host == 'auth.example.com'
          req.respond_with(200, { 'token' => 'authurl-token', 'expires' => now_ms + 3_600_000 })
        else
          req.respond_with(200, { 'channelId' => 'test' })
        end
      end
    )
    client = rest_client(
      mock_http,
      auth_url: 'https://auth.example.com/token',
      auth_headers: { 'X-Custom-Header' => 'custom-value', 'X-API-Key' => 'my-api-key' }
    )

    client.request(:get, '/channels/test')

    auth_request = captured_requests[0]
    expect(auth_request.headers['X-Custom-Header']).to eq('custom-value')
    expect(auth_request.headers['X-API-Key']).to eq('my-api-key')
  end

  # UTS: rest/unit/RSA8c/authurl-query-params-3
  it 'RSA8c - authUrl with query params',
     deviation: 'a JSON TokenDetails from an authUrl without "issued" is read as a TokenRequest' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.host == 'auth.example.com'
          req.respond_with(200, { 'token' => 'authurl-token', 'expires' => now_ms + 3_600_000 })
        else
          req.respond_with(200, { 'channelId' => 'test' })
        end
      end
    )
    client = rest_client(
      mock_http,
      auth_url: 'https://auth.example.com/token',
      auth_params: { 'client_id' => 'my-client', 'scope' => 'publish:*' }
    )

    client.request(:get, '/channels/test')

    auth_request = captured_requests[0]
    expect(auth_request.url.query_params['client_id']).to eq('my-client')
    expect(auth_request.url.query_params['scope']).to eq('publish:*')
  end

  # UTS: rest/unit/RSA8c/authurl-returns-jwt-4
  it 'RSA8c - authUrl returning JWT string' do
    captured_requests = []
    jwt = 'eyJhbGciOiJIUzI1NiJ9.jwt-body.signature'

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.host == 'auth.example.com'
          req.respond_with(200, jwt, { 'Content-Type' => 'text/plain' })
        else
          req.respond_with(200, { 'channelId' => 'test' })
        end
      end
    )
    client = rest_client(mock_http, auth_url: 'https://auth.example.com/jwt')

    client.request(:get, '/channels/test')

    api_request = captured_requests[1]
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(api_request.headers['Authorization']).to eq(bearer(jwt))
  end

  # UTS: rest/unit/RSA8d/callback-error-propagated-4
  it 'RSA8d - authCallback error propagated' do
    captured_requests = []

    auth_callback = ->(_params) { raise 'Authentication server unavailable' }

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channelId' => 'test' })
      end
    )
    client = rest_client(mock_http, auth_callback: auth_callback)

    expect { client.request(:get, '/channels/test') }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.message).to include('Authentication server unavailable')
    }

    expect(captured_requests.length).to eq(0)
  end

  # UTS: rest/unit/RSA8c/authurl-error-propagated-5
  it 'RSA8c - authUrl error propagated' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.host == 'auth.example.com'
          req.respond_with(500, { 'error' => 'Internal server error' })
        else
          req.respond_with(200, { 'channelId' => 'test' })
        end
      end
    )
    client = rest_client(mock_http, auth_url: 'https://auth.example.com/token')

    expect { client.request(:get, '/channels/test') }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      # The specification's own disjunction: `error.statusCode == 500 OR error.message CONTAINS "auth"`.
      expect(error.status == 500 || error.message.include?('auth')).to be(true)
    }

    expect(captured_requests.length).to eq(1)
    expect(captured_requests[0].url.host).to eq('auth.example.com')
  end
end
