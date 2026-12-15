# frozen_string_literal: true

# Derived from uts/rest/unit/auth/auth_scheme.md in ably/specification.
#
# Spec points: RSA1, RSA2, RSA3, RSA4, RSA4a2, RSA11, RSC1b, RSC18

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/auth/auth_scheme' do
  # UTS: rest/unit/RSA4/basic-auth-key-only-0
  it 'RSA4 - Basic auth with API key only' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channelId' => 'test' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.request(:get, '/channels/test')

    request = captured_requests[0]
    expected_auth = "Basic #{Base64.strict_encode64('appId.keyId:keySecret')}"
    expect(request.headers['Authorization']).to eq(expected_auth)
  end

  # UTS: rest/unit/RSA3/token-auth-explicit-token-0
  it 'RSA3 - Token auth with explicit token' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channelId' => 'test' })
      end
    )
    client = rest_client(mock_http, token: 'explicit-token-string')

    client.request(:get, '/channels/test')

    request = captured_requests[0]
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(request.headers['Authorization']).to eq(bearer('explicit-token-string'))
  end

  # UTS: rest/unit/RSA3/token-auth-token-details-1
  it 'RSA3 - Token auth with TokenDetails' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channelId' => 'test' })
      end
    )
    client = rest_client(
      mock_http,
      token_details: Ably::Models::TokenDetails.new(token: 'token-from-details', expires: now_ms + 3_600_000)
    )

    client.request(:get, '/channels/test')

    request = captured_requests[0]
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(request.headers['Authorization']).to eq(bearer('token-from-details'))
  end

  # UTS: rest/unit/RSA4/use-token-auth-forced-1
  it 'RSA4 - useTokenAuth forces token auth' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.path.match?(%r{/keys/.*/requestToken})
          req.respond_with(200, { 'token' => 'obtained-token', 'expires' => now_ms + 3_600_000 })
        else
          req.respond_with(200, { 'channelId' => 'test' })
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_token_auth: true)

    client.request(:get, '/channels/test')

    api_request = captured_requests[1]
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(api_request.headers['Authorization']).to eq(bearer('obtained-token'))
  end

  # UTS: rest/unit/RSA4/auth-callback-triggers-token-2
  it 'RSA4 - authCallback triggers token auth' do
    captured_requests = []

    auth_callback = lambda do |_params|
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

    request = captured_requests[0]
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(request.headers['Authorization']).to eq(bearer('callback-token'))
  end

  # UTS: rest/unit/RSA4/authurl-triggers-token-3
  it 'RSA4 - authUrl triggers token auth',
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

    api_request = captured_requests[1]
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(api_request.headers['Authorization']).to eq(bearer('authurl-token'))
  end

  # UTS: rest/unit/RSC1b/no-auth-method-error-0
  it 'RSC1b - Error when no auth method available',
     deviation: 'no credentials raises an ArgumentError at construction, without code 40106' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channelId' => 'test' })
      end
    )

    # NOTE: the specification constructs the client in its setup and expects the request to
    # fail. Whether the error comes from the constructor or the first request is left open,
    # so both are inside the expectation.
    expect {
      client = rest_client(mock_http, key: nil)
      client.request(:get, '/channels/test')
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40106)
    }

    expect(captured_requests.length).to eq(0)
  end

  # UTS: rest/unit/RSA4a2/expired-token-no-renewal-0
  it 'RSA4a2 - Error when token expired and no renewal method',
     deviation: 'expiry is judged locally without a server time offset, then renewal fails without 40171' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        # Server rejects the (expired) token with a token error
        req.respond_with(401, { 'error' => { 'code' => 40142, 'statusCode' => 401, 'message' => 'Token expired' } })
      end
    )
    client = rest_client(
      mock_http,
      token_details: Ably::Models::TokenDetails.new(token: 'expired-token', expires: now_ms - 1000)
    )

    expect { client.request(:get, '/channels/test') }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40171)
    }

    # One request, which the server rejected; RSA4a2 forbids a retry
    expect(captured_requests.length).to eq(1)
  end

  # UTS: rest/unit/RSA1/token-auth-takes-precedence-0
  it 'RSA1 - Auth method priority' do
    captured_requests = []

    auth_callback = lambda do |_params|
      Ably::Models::TokenDetails.new(token: 'callback-token', expires: now_ms + 3_600_000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channelId' => 'test' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', auth_callback: auth_callback)

    client.request(:get, '/channels/test')

    request = captured_requests[0]
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(request.headers['Authorization']).to eq(bearer('callback-token'))
  end

  # UTS: rest/unit/RSA2/basic-auth-header-format-0
  it 'RSA2, RSA11 - Basic auth header format' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channelId' => 'test' })
      end
    )
    client = rest_client(mock_http, key: 'app123.key456:secretXYZ')

    client.request(:get, '/channels/test')

    request = captured_requests[0]

    expected = "Basic #{Base64.strict_encode64('app123.key456:secretXYZ')}"
    expect(request.headers['Authorization']).to eq(expected)

    expect(request.headers['Authorization']).to include('Basic ')
  end

  # UTS: rest/unit/RSC18/token-auth-over-non-tls-0
  it 'RSC18 - Token auth allowed over non-TLS' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channelId' => 'test', 'status' => { 'isActive' => true } })
      end
    )
    client = rest_client(mock_http, token: 'explicit-token', tls: false)

    client.channels.get('test').status

    request = captured_requests[0]
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(request.headers['Authorization']).to eq(bearer('explicit-token'))

    expect(request.url.scheme).to eq('http')
  end
end
