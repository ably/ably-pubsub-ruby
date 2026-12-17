# frozen_string_literal: true

# Derived from uts/realtime/integration/proxy/rest_faults.md in ably/specification.
#
# Spec points: RSC10, RSC15m, REC2c2, RTL6

require 'uts/uts_helper'

# Proxy integration tests run through ably/uts-proxy (spec/uts/helpers/proxy.rb).
# proxy_rest_client and proxy_realtime_client give the specification's
# endpoint: "localhost", the session's port, tls: false and useBinaryProtocol: false. The
# specification's AFTER EACH cleanup is the harness's: every client is closed, then every
# session.
RSpec.describe 'UTS realtime/integration/proxy/rest_faults' do
  let(:api_key) { sandbox.key_str }

  # The specification's request_token_from_sandbox(api_key): a TokenDetails from an inner
  # client pointed directly at the sandbox (bypassing the proxy), so that token requests
  # are never intercepted by proxy fault-injection rules.
  def request_token_from_sandbox(api_key)
    inner_rest = sandbox_rest_client(api_key)
    inner_rest.auth.request_token
  end

  def http_requests_to(log, path)
    log.select { |event| event['type'] == 'http_request' && event['path'].include?(path) }
  end

  # UTS: realtime/proxy/RSC10/token-renewal-on-401-0
  it 'RSC10 - Token renewal on HTTP 401 (40142)' do
    # Track authCallback invocations
    auth_callback_count = 0

    # Create proxy session that returns 401 on the first channel request
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'http_request', 'pathContains' => '/channels/' },
        'action' => {
          'type' => 'http_respond',
          'status' => 401,
          'body' => { 'error' => { 'code' => 40142, 'statusCode' => 401, 'message' => 'Token expired' } }
        },
        'times' => 1,
        'comment' => 'RSC10: Return 401 on first channel request, then passthrough'
      }]
    )

    # Use token auth with authCallback so the SDK can renew.
    # NOTE: the specification's callback returns an Ably Token from requestToken(), which
    # the sandbox refuses from this server-package client with 40167 once the renewed
    # request reaches it (ably/specification#617). A JWT authCallback stands in: the test
    # is about the renewal and retry, not the token request.
    jwt_callback = jwt_auth_callback
    client = proxy_rest_client(session, auth_callback: lambda do |token_params|
      auth_callback_count += 1
      jwt_callback.call(token_params)
    end)

    channel_name = "test-RSC10-token-renewal-#{random_id}"
    channel = client.channels.get(channel_name)

    # Publish a message -- first request gets 401, SDK renews token, retries
    result = channel.publish('test-event', 'hello')

    # Publish completed successfully (no error thrown)
    expect(result).to be_a(Ably::Models::PublishResult)

    # authCallback was called at least twice (initial token + renewal after 401)
    expect(auth_callback_count).to be >= 2

    # Proxy event log shows two HTTP requests to the channel endpoint
    log = session.get_log
    http_requests = http_requests_to(log, '/channels/')
    expect(http_requests.length).to be >= 2

    # First request was intercepted (got 401), second request passed through (got 2xx)
    http_responses = log.select { |event| event['type'] == 'http_response' }
    expect(http_responses[0]['status']).to eq(401)
    expect([200, 201]).to include(http_responses[1]['status'])
  end

  # UTS: realtime/proxy/RSC15m/http-503-no-fallback-0
  it 'RSC15m / REC2c2 - HTTP 503 error with fallback hosts disabled' do
    # Create proxy session that returns 503 on the first channel request
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'http_request', 'pathContains' => '/channels/' },
        'action' => {
          'type' => 'http_respond',
          'status' => 503,
          'body' => { 'error' => { 'code' => 50300, 'statusCode' => 503, 'message' => 'Service temporarily unavailable' } }
        },
        'times' => 1,
        'comment' => 'RSC15m: Return 503 on first channel request'
      }]
    )

    # Use token auth with authCallback (Basic auth is prohibited over non-TLS per RSC18).
    client = proxy_rest_client(session, auth_callback: ->(_token_params) { request_token_from_sandbox(api_key) })

    channel_name = "test-RSC15m-503-error-#{random_id}"
    channel = client.channels.get(channel_name)

    # Try to publish a message -- should fail with 503 error
    expect { channel.publish('test-event', 'hello') }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      # The error propagates to the caller with the correct error code
      expect(error.code).to eq(50300)
      expect(error.status).to eq(503)
    }

    # Proxy event log shows only one HTTP request to the channel endpoint
    # (no fallback attempts since endpoint="localhost" disables fallback hosts)
    log = session.get_log
    http_requests = http_requests_to(log, '/channels/')
    expect(http_requests.length).to eq(1)
  end

  # UTS: realtime/proxy/RTL6/publish-history-through-proxy-0
  it 'RTL6 - End-to-end publish and history through proxy' do
    # Create proxy session with no rules (pure passthrough)
    session = create_proxy_session(rules: [])

    # Both clients use a JWT authCallback signed locally with the key's name and secret
    # (no outbound request needed): jwt_auth_callback.

    # Create Realtime client through proxy for publishing.
    realtime_client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    # Create REST client through proxy for history retrieval.
    rest_client = proxy_rest_client(session, auth_callback: jwt_auth_callback)

    channel_name = "test-RTL6-publish-history-#{random_id}"
    realtime_channel = realtime_client.channels.get(channel_name)
    rest_channel = rest_client.channels.get(channel_name)

    # Connect Realtime client through proxy and wait until connected
    # (connect blocks until CONNECTED, and raises on FAILED/SUSPENDED)
    realtime_client.connect(timeout: 15)

    # Attach to the channel
    realtime_channel.attach
    await_state(realtime_channel, :attached, timeout: 10)

    # Publish a message via Realtime
    realtime_channel.publish('test-msg', 'hello world')

    # Poll history via REST until the published message appears.
    # History is eventually consistent so a single immediate read may return nothing.
    history = poll_until('the published message in history', interval: 0.5, timeout: 10) do
      result = rest_channel.history
      result.items.length.positive? ? result : nil
    end

    # History contains the published message
    expect(history.items.length).to be >= 1

    # Find the published message in history
    published_msg = history.items.find { |message| message.name == 'test-msg' }
    expect(published_msg).not_to be_nil
    expect(published_msg.data).to eq('hello world')

    # Proxy event log shows both WebSocket and HTTP traffic
    log = session.get_log

    # At least one WebSocket connection was made (Realtime client)
    ws_connects = log.select { |event| event['type'] == 'ws_connect' }
    expect(ws_connects.length).to be >= 1

    # At least one HTTP request was made (REST history call + token requests)
    http_requests = log.select { |event| event['type'] == 'http_request' }
    expect(http_requests.length).to be >= 1

    # Close the Realtime client
    close_client(realtime_client, timeout: 10)
  end
end
