# frozen_string_literal: true

# Derived from uts/rest/unit/auth/token_details.md in ably/specification.
#
# Spec points: RSA16, RSA16a, RSA16b, RSA16c, RSA16d
#
# The specification's Auth#tokenDetails is ably-ruby's Auth#current_token_details.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/auth/token_details' do
  channel_status = { 'channelId' => 'test', 'status' => { 'isActive' => true } }
  client_id_change = 'a renewed token whose clientId differs from the last one is rejected with 40012'

  # UTS: rest/unit/RSA16a/token-from-callback-0
  it 'RSA16a - tokenDetails reflects token from authCallback' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, channel_status) }
    )
    client = rest_client(mock_http, auth_callback: lambda { |_params|
      Ably::Models::TokenDetails.new(
        token: 'callback-token-abc',
        expires: now_ms + 3600000,
        issued: now_ms,
        clientId: 'my-client'
      )
    })

    # Force token acquisition by making a request
    client.channels.get('test').status

    expect(client.auth.current_token_details).not_to be_nil
    expect(client.auth.current_token_details.token).to eq('callback-token-abc')
    expect(client.auth.current_token_details.client_id).to eq('my-client')
    expect(client.auth.current_token_details.expires).not_to be_nil
    expect(client.auth.current_token_details.issued).not_to be_nil
  end

  # UTS: rest/unit/RSA16a/token-from-request-token-1
  it 'RSA16a - tokenDetails reflects token from requestToken' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        if req.path =~ %r{/keys/.*/requestToken}
          req.respond_with(200, {
            'token' => 'requested-token-xyz',
            'expires' => now_ms + 3600000,
            'issued' => now_ms,
            'keyName' => 'appId.keyId',
            'clientId' => 'token-client'
          })
        else
          req.respond_with(200, channel_status)
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Explicitly authorize to get a token
    client.auth.authorize

    expect(client.auth.current_token_details).not_to be_nil
    expect(client.auth.current_token_details.token).to eq('requested-token-xyz')
    expect(client.auth.current_token_details.client_id).to eq('token-client')
  end

  # UTS: rest/unit/RSA16b/token-string-in-options-0
  it 'RSA16b - tokenDetails created from token string in ClientOptions' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, channel_status) }
    )
    # Provide only a token string, not full TokenDetails
    client = rest_client(mock_http, token: 'standalone-token-string')

    token_details = client.auth.current_token_details

    expect(token_details).not_to be_nil
    expect(token_details.token).to eq('standalone-token-string')
    # Other fields should be null since we only had the token string
    expect(token_details.expires).to be_nil
    expect(token_details.issued).to be_nil
    expect(token_details.client_id).to be_nil
    expect(token_details.capability).to be_nil
  end

  # UTS: rest/unit/RSA16b/token-string-from-callback-1
  it 'RSA16b - tokenDetails created from token string in authCallback' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, channel_status) }
    )
    # authCallback returns just a token string, not TokenDetails
    client = rest_client(mock_http, auth_callback: ->(_params) { 'just-a-token-string' })

    # Force token acquisition
    client.channels.get('test').status

    expect(client.auth.current_token_details).not_to be_nil
    expect(client.auth.current_token_details.token).to eq('just-a-token-string')
    # Other fields should be null
    expect(client.auth.current_token_details.expires).to be_nil
    expect(client.auth.current_token_details.issued).to be_nil
  end

  # UTS: rest/unit/RSA16c/set-on-instantiation-0
  it 'RSA16c - tokenDetails set on instantiation with tokenDetails option' do
    initial_token = Ably::Models::TokenDetails.new(
      token: 'initial-token',
      expires: now_ms + 3600000,
      issued: now_ms,
      clientId: 'initial-client'
    )

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, channel_status) }
    )
    client = rest_client(mock_http, token_details: initial_token)

    token_details = client.auth.current_token_details

    expect(token_details).not_to be_nil
    expect(token_details.token).to eq('initial-token')
    expect(token_details.client_id).to eq('initial-client')
  end

  # UTS: rest/unit/RSA16c/updated-after-authorize-1
  it 'RSA16c - tokenDetails updated after explicit authorize()', deviation: client_id_change do
    token_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, channel_status) }
    )
    client = rest_client(mock_http, auth_callback: lambda { |_params|
      token_count += 1
      Ably::Models::TokenDetails.new(
        token: "token-v#{token_count}",
        expires: now_ms + 3600000,
        clientId: "client-v#{token_count}"
      )
    })

    # First authorize
    client.auth.authorize
    first_token = client.auth.current_token_details

    # Second authorize
    client.auth.authorize
    second_token = client.auth.current_token_details

    expect(first_token.token).to eq('token-v1')
    expect(first_token.client_id).to eq('client-v1')

    expect(second_token.token).to eq('token-v2')
    expect(second_token.client_id).to eq('client-v2')

    # Verify it's actually updated, not the same object
    expect(first_token.token).not_to eq(second_token.token)
  end

  # UTS: rest/unit/RSA16c/updated-after-expiry-renewal-2
  it 'RSA16c - tokenDetails updated after library-initiated renewal on expiry',
     deviation: "#{client_id_change}; expiry is also judged locally without a server time offset" do
    test_clock = enable_fake_timers
    token_count = 0
    token_v1_expires = nil
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.headers['Authorization'] == bearer('token-v1') && test_clock.now >= token_v1_expires
          # The server rejects the first token once it has expired
          req.respond_with(401, { 'error' => { 'code' => 40142, 'statusCode' => 401, 'message' => 'Token expired' } })
        else
          req.respond_with(200, channel_status)
        end
      end
    )
    client = rest_client(mock_http, auth_callback: lambda { |_params|
      token_count += 1
      expires = test_clock.now + 1000 # Expires in 1 second
      token_v1_expires = expires if token_count == 1
      Ably::Models::TokenDetails.new(
        token: "token-v#{token_count}",
        expires: expires,
        clientId: "client-v#{token_count}"
      )
    })

    # First request - gets initial token
    client.channels.get('test').status
    first_token = client.auth.current_token_details

    # Advance time past token expiry
    test_clock.advance(2000)

    # Second request - the expired token is rejected, triggering renewal
    client.channels.get('test').status
    second_token = client.auth.current_token_details

    expect(first_token.token).to eq('token-v1')
    expect(second_token.token).to eq('token-v2')

    # Renewed once, after the server rejected the expired token
    expect(token_count).to eq(2)
    status_requests = captured_requests.select { |r| r.path == '/channels/test' }
    expect(status_requests.length).to eq(3)
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(status_requests[0].headers['Authorization']).to eq(bearer('token-v1'))
    expect(status_requests[1].headers['Authorization']).to eq(bearer('token-v1'))
    expect(status_requests[2].headers['Authorization']).to eq(bearer('token-v2'))
  end

  # UTS: rest/unit/RSA16c/updated-after-40142-renewal-3
  it 'RSA16c - tokenDetails updated after library-initiated renewal on 40142 error', deviation: client_id_change do
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        request_count += 1
        if request_count == 1
          # First request fails with token expired error
          req.respond_with(401, {
            'error' => { 'code' => 40142, 'statusCode' => 401, 'message' => 'Token expired' }
          })
        else
          # Subsequent requests succeed
          req.respond_with(200, channel_status)
        end
      end
    )

    token_count = 0

    client = rest_client(mock_http, auth_callback: lambda { |_params|
      token_count += 1
      Ably::Models::TokenDetails.new(
        token: "token-v#{token_count}",
        expires: now_ms + 3600000,
        clientId: "client-v#{token_count}"
      )
    })

    # First get a token
    client.auth.authorize
    first_token = client.auth.current_token_details

    # Make a request that will fail with 40142, triggering renewal
    client.channels.get('test').status
    second_token = client.auth.current_token_details

    expect(first_token.token).to eq('token-v1')
    expect(second_token.token).to eq('token-v2')
  end

  # UTS: rest/unit/RSA16d/null-with-basic-auth-0
  it 'RSA16d - tokenDetails is null when using basic auth' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, channel_status) }
    )
    # Client with only API key - uses basic auth
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Make a request using basic auth (no token)
    client.channels.get('test').status

    # Should be null because we're using basic auth, not token auth
    expect(client.auth.current_token_details).to be_nil
  end

  # UTS: rest/unit/RSA16d/null-before-token-obtained-1
  it 'RSA16d - tokenDetails is null before any token is obtained' do
    # The specification builds this client without installing a mock. One is installed
    # here only because rest_client needs one; no request is made.
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, channel_status) }
    )
    # Client configured for token auth but no request made yet
    client = rest_client(mock_http, auth_callback: lambda { |_params|
      Ably::Models::TokenDetails.new(token: 'my-token', expires: now_ms + 3600000)
    })

    # Don't make any requests - just check tokenDetails
    token_details = client.auth.current_token_details

    # Should be null because no token has been obtained yet
    expect(token_details).to be_nil
  end

  # UTS: rest/unit/RSA16d/null-after-invalidation-2
  it 'RSA16d - tokenDetails is null after token invalidation',
     deviation: 'current_token_details keeps a token the server rejected when renewal fails' do
    callback_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        # Always fail with token error
        req.respond_with(401, {
          'error' => { 'code' => 40142, 'statusCode' => 401, 'message' => 'Token expired' }
        })
      end
    )
    client = rest_client(mock_http, auth_callback: lambda { |_params|
      callback_count += 1
      if callback_count == 1
        Ably::Models::TokenDetails.new(token: 'first-token', expires: now_ms + 3600000)
      else
        # Second callback fails - cannot renew
        raise Ably::Exceptions::BaseAblyException, 'Cannot obtain new token'
      end
    })

    # First authorize succeeds
    client.auth.authorize
    expect(client.auth.current_token_details).not_to be_nil
    expect(client.auth.current_token_details.token).to eq('first-token')

    # Make a request that fails with 40142
    # Renewal will be attempted but will fail
    expect { client.channels.get('test').status }.to raise_error(Ably::Exceptions::BaseAblyException)

    # After failed renewal, tokenDetails should be null
    # (the old token is invalid and we couldn't get a new one)
    expect(client.auth.current_token_details).to be_nil
  end

  # UTS: rest/unit/RSA16d/null-after-switch-to-basic-3
  it 'RSA16d - tokenDetails is null after switching from token to basic auth',
     spec_error: 'RSA10a: authorize() always ensures token auth, so it cannot switch a client to basic auth' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, channel_status) }
    )
    client = rest_client(mock_http, auth_callback: lambda { |_params|
      Ably::Models::TokenDetails.new(token: 'my-token', expires: now_ms + 3600000)
    })

    # First use token auth
    client.auth.authorize
    expect(client.auth.current_token_details).not_to be_nil

    # Now authorize with basic auth (providing key in authOptions)
    client.auth.authorize(nil, key: 'appId.keyId:keySecret', use_token_auth: false)

    # After switching to basic auth, tokenDetails should be null
    expect(client.auth.current_token_details).to be_nil
  end

  # UTS: rest/unit/RSA16a/preserved-across-requests-0
  it 'RSA16a - tokenDetails preserved across multiple successful requests' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, channel_status) }
    )
    client = rest_client(mock_http, auth_callback: lambda { |_params|
      Ably::Models::TokenDetails.new(
        token: 'stable-token',
        expires: now_ms + 3600000,
        clientId: 'stable-client'
      )
    })

    # Make multiple requests
    client.channels.get('test').status
    first_check = client.auth.current_token_details

    client.channels.get('test').status
    second_check = client.auth.current_token_details

    client.channels.get('test').status
    third_check = client.auth.current_token_details

    # Token should remain the same across requests (not re-fetched)
    expect(first_check.token).to eq('stable-token')
    expect(second_check.token).to eq('stable-token')
    expect(third_check.token).to eq('stable-token')
  end

  # UTS: rest/unit/RSA16a/reflects-capability-1
  it 'RSA16a - tokenDetails reflects capability from token' do
    capability = '{"channel1":["publish","subscribe"],"channel2":["subscribe"]}'

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, channel_status) }
    )
    client = rest_client(mock_http, auth_callback: lambda { |_params|
      Ably::Models::TokenDetails.new(
        token: 'capable-token',
        expires: now_ms + 3600000,
        capability: capability
      )
    })

    client.channels.get('test').status

    expect(client.auth.current_token_details).not_to be_nil
    # DEVIATION: TD5 has capability as the JSON string; ably-ruby's
    # TokenDetails#capability parses it and returns a Hash. See the deviations fragment.
    expect(client.auth.current_token_details.capability).to eq(JSON.parse(capability))
  end
end
