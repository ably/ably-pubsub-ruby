# frozen_string_literal: true

# Derived from uts/rest/unit/auth/token_renewal.md in ably/specification.
#
# Spec points: RSA4a2, RSA4b, RSA4b1, RSC10

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/auth/token_renewal' do
  # UTS: rest/unit/RSA4b/renewal-on-40142-0
  it 'RSA4b - token renewal on expiry rejection' do
    callback_count = 0
    tokens = ['first-token', 'second-token']
    captured_requests = []
    request_count = 0

    auth_callback = lambda do |_params|
      token = tokens[callback_count]
      callback_count += 1
      Ably::Models::TokenDetails.new(token: token, expires: now_ms + 3600000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        if request_count == 1
          # First request fails with token expired
          req.respond_with(401, {
            'error' => { 'code' => 40142, 'statusCode' => 401, 'message' => 'Token expired' }
          })
        else
          # Second request (after renewal) succeeds
          req.respond_with(200, [{ 'channel' => 'test' }])
        end
      end
    )
    client = rest_client(mock_http, auth_callback: auth_callback)

    result = client.channels.get('test').history

    # authCallback was called twice (initial + renewal)
    expect(callback_count).to eq(2)

    # Two HTTP requests were made
    expect(request_count).to eq(2)

    # First request used first token
    expect(captured_requests[0].headers['Authorization']).to eq(bearer('first-token'))

    # Second request used renewed token
    expect(captured_requests[1].headers['Authorization']).to eq(bearer('second-token'))

    # Final result is successful
    expect(result.items).to be_a(Array)
  end

  # UTS: rest/unit/RSA4b/renewal-on-40140-1
  it 'RSA4b - token renewal on 40140 error' do
    callback_count = 0
    request_count = 0

    auth_callback = lambda do |_params|
      callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{callback_count}", expires: now_ms + 3600000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        request_count += 1
        if request_count == 1
          # First attempt fails with 40140
          req.respond_with(401, {
            'error' => { 'code' => 40140, 'statusCode' => 401, 'message' => 'Token error' }
          })
        else
          # Retry succeeds
          req.respond_with(200, [])
        end
      end
    )
    client = rest_client(mock_http, auth_callback: auth_callback)

    client.channels.get('test').history

    expect(callback_count).to eq(2)
    expect(request_count).to eq(2)
  end

  # UTS: rest/unit/RSA4b1/preemptive-renewal-0
  it 'RSA4b1 - pre-emptive token renewal' do
    callback_count = 0
    captured_requests = []

    auth_callback = lambda do |_params|
      callback_count += 1
      if callback_count == 1
        # First token is already expired
        Ably::Models::TokenDetails.new(token: 'expired-token', expires: now_ms - 1000)
      else
        Ably::Models::TokenDetails.new(token: 'fresh-token', expires: now_ms + 3600000)
      end
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        # Only success response (no 401 expected)
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, auth_callback: auth_callback)

    # Force initial token acquisition
    client.auth.authorize

    # This should detect expired token and renew before request
    client.channels.get('test').history

    # Callback was called twice (initial + pre-emptive renewal)
    expect(callback_count).to eq(2)

    # Only ONE HTTP request to the API (history)
    # No failed request with expired token
    requests_to_history = captured_requests.select { |r| r.path == '/channels/test/messages' }
    expect(requests_to_history.length).to eq(1)
    expect(requests_to_history[0].headers['Authorization']).to eq(bearer('fresh-token'))
  end

  # UTS: rest/unit/RSA4a2/no-renewal-without-callback-0
  it 'RSA4a2 - no renewal without authCallback',
     deviation: 'a token error with no means of renewal is raised as-is, not as 40171' do
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        request_count += 1
        req.respond_with(401, {
          'error' => { 'code' => 40142, 'statusCode' => 401, 'message' => 'Token expired' }
        })
      end
    )
    # Client with explicit token but no authCallback
    client = rest_client(mock_http, token: 'static-token')

    expect { client.channels.get('test').history }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40171)
    }

    # Only one request was made (no retry)
    expect(request_count).to eq(1)
  end

  # UTS: rest/unit/RSA4b/renewal-via-authurl-2
  it 'RSA4b - renewal with authUrl',
     deviation: 'an authUrl TokenDetails without issued is taken for a TokenRequest' do
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1

        if req.url.host == 'example.com'
          # authUrl requests - return tokens
          if request_count == 1
            req.respond_with(200, { 'token' => 'first-token', 'expires' => now_ms + 3600000 })
          else
            # Second token request (renewal)
            req.respond_with(200, { 'token' => 'second-token', 'expires' => now_ms + 3600000 })
          end
        elsif request_count == 2
          # API requests
          # First API request fails
          req.respond_with(401, { 'error' => { 'code' => 40142, 'message' => 'Token expired' } })
        else
          # Retry succeeds
          req.respond_with(200, [])
        end
      end
    )
    client = rest_client(mock_http, auth_url: 'https://example.com/auth')

    client.channels.get('test').history

    # Two requests to authUrl
    auth_requests = captured_requests.select { |r| r.url.host == 'example.com' }
    expect(auth_requests.length).to eq(2)

    # Two requests to Ably API
    api_requests = captured_requests.reject { |r| r.url.host == 'example.com' }
    expect(api_requests.length).to eq(2)

    # Second API request used renewed token
    expect(api_requests[1].headers['Authorization']).to eq(bearer('second-token'))
  end

  # UTS: rest/unit/RSA4b/renewal-limit-no-loop-3
  it 'RSA4b - renewal limit' do
    callback_count = 0
    request_count = 0

    auth_callback = lambda do |_params|
      callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{callback_count}", expires: now_ms + 3600000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        request_count += 1
        # Always return token expired
        req.respond_with(401, { 'error' => { 'code' => 40142, 'message' => 'Token expired' } })
      end
    )
    client = rest_client(mock_http, auth_callback: auth_callback)

    # Should eventually give up
    expect { client.channels.get('test').history }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40142)
    }

    # The library MUST retry at most once per original request (one renewal
    # attempt). After the renewed token is also rejected, the error is
    # propagated to the caller.
    expect(callback_count).to eq(2) # Initial token + one renewal
    expect(request_count).to eq(2) # Original request + one retry
  end

  # UTS: rest/unit/RSC10/request-retried-after-renewal-0
  it 'RSC10 - REST request retried after token renewal' do
    callback_count = 0
    captured_requests = []

    auth_callback = lambda do |_params|
      callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{callback_count}", expires: now_ms + 3600000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.headers['Authorization'] == bearer('token-1')
          # First token is rejected
          req.respond_with(401, {
            'error' => { 'code' => 40142, 'statusCode' => 401, 'message' => 'Token expired' }
          })
        else
          # Renewed token succeeds - return channel status
          req.respond_with(200, {
            'channelId' => 'test',
            'status' => { 'isActive' => true, 'occupancy' => { 'metrics' => { 'connections' => 0 } } }
          })
        end
      end
    )
    client = rest_client(mock_http, auth_callback: auth_callback)

    # Call channel.status() - the caller should not see the 401/renewal
    result = client.channels.get('test').status

    # The call succeeded transparently
    expect(result).to be_a(Ably::Models::ChannelDetails)

    # Two HTTP requests were made to /channels/test (original + retry)
    channel_requests = captured_requests.select { |r| r.path == '/channels/test' }
    expect(channel_requests.length).to eq(2)

    # Auth callback was called twice (initial token + renewal)
    expect(callback_count).to eq(2)

    # First request used first token, second used renewed token
    expect(channel_requests[0].headers['Authorization']).to eq(bearer('token-1'))
    expect(channel_requests[1].headers['Authorization']).to eq(bearer('token-2'))
  end

  # UTS: rest/unit/RSC10b/non-token-401-no-renewal-0
  it 'RSC10b - non-token 401 errors MUST NOT trigger token renewal' do
    callback_count = 0
    request_count = 0

    auth_callback = lambda do |_params|
      callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{callback_count}", expires: now_ms + 3600000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        request_count += 1
        # Return a 401 with a non-token error code
        req.respond_with(401, {
          'error' => { 'code' => 40100, 'statusCode' => 401, 'message' => 'Unauthorized' }
        })
      end
    )
    client = rest_client(mock_http, auth_callback: auth_callback)

    expect { client.channels.get('test').status }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40100)
    }

    # Only one HTTP request - no retry
    expect(request_count).to eq(1)

    # Auth callback was called once (initial token only, no renewal)
    expect(callback_count).to eq(1)
  end

  # UTS: rest/unit/RSA4b/renewal-msgpack-response-4
  it 'RSA4b - token renewal with MessagePack error response' do
    callback_count = 0
    request_count = 0

    auth_callback = lambda do |_params|
      callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{callback_count}", expires: now_ms + 3600000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        request_count += 1
        if request_count == 1
          # First request fails with token expired - returned as msgpack
          req.respond_with(
            401,
            MessagePack.pack({ 'error' => { 'code' => 40142, 'statusCode' => 401, 'message' => 'Token expired' } }),
            { 'Content-Type' => 'application/x-msgpack' }
          )
        else
          # Retry succeeds - channel status returned as msgpack
          req.respond_with(
            200,
            MessagePack.pack({
              'channelId' => 'test',
              'status' => { 'isActive' => true, 'occupancy' => { 'metrics' => { 'connections' => 0 } } }
            }),
            { 'Content-Type' => 'application/x-msgpack' }
          )
        end
      end
    )
    client = rest_client(mock_http, auth_callback: auth_callback, use_binary_protocol: true)

    result = client.channels.get('test').status

    # Auth callback was called twice (initial + renewal)
    expect(callback_count).to eq(2)

    # Two HTTP requests were made (original + retry)
    expect(request_count).to eq(2)

    # Result is successful
    expect(result).to be_a(Ably::Models::ChannelDetails)
  end
end
