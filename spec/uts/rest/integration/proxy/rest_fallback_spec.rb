# frozen_string_literal: true

# Derived from uts/rest/integration/proxy/rest_fallback.md in ably/specification.
#
# Spec points: RSC15l, RSC15l2, RSC15l4, RSL1k4

require 'uts/uts_helper'
require 'socket'

# Proxy integration tests run through ably/uts-proxy (spec/uts/helpers/proxy.rb).
# proxy_rest_client gives the specification's endpoint: "localhost", the session's port,
# tls: false and useBinaryProtocol: false. The specification's AFTER EACH cleanup is the
# harness's: every session is closed when the test ends.
RSpec.describe 'UTS rest/integration/proxy/rest_fallback' do
  # The specification's token_auth_callback(api_key): fetches a TokenDetails from an inner
  # client pointed directly at the sandbox (bypassing the proxy), so that token requests
  # are never intercepted by proxy fault-injection rules.
  def token_auth_callback(api_key)
    lambda do |_token_params|
      inner_rest = sandbox_rest_client(api_key)
      inner_rest.auth.request_token
    end
  end

  def http_requests_to(log, path, method: nil)
    log.select do |event|
      event['type'] == 'http_request' && event['path'].include?(path) && (method.nil? || event['method'] == method)
    end
  end

  # A local port nothing listens on: bound, then released at once.
  def non_listening_port
    server = TCPServer.new('127.0.0.1', 0)
    server.addr[1]
  ensure
    server&.close
  end

  # UTS: rest/proxy/RSC15l2/timeout-triggers-fallback-0
  it 'RSC15l2 - Request timeout triggers fallback via proxy' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'http_request', 'pathContains' => '/time' },
        'action' => { 'type' => 'http_delay', 'delayMs' => 20_000 },
        'times' => 1,
        'comment' => 'RSC15l2: Delay first /time request beyond httpRequestTimeout'
      }]
    )

    # NOTE: ably-ruby's http_request_timeout is in seconds.
    client = proxy_rest_client(session, auth_callback: token_auth_callback(sandbox.key_str),
                                        fallback_hosts: ['localhost'],
                                        http_request_timeout: 3)

    result = client.time

    # The request should succeed (retried on fallback after timeout)
    # NOTE: ably-ruby's time() returns the server time as a Time.
    expect(result).to be_a(Time)

    # Proxy event log shows at least two HTTP requests to /time
    log = session.get_log
    http_requests = http_requests_to(log, '/time')
    expect(http_requests.length).to be >= 2
  end

  # UTS: rest/proxy/RSC15l4/cloudfront-header-fallback-0
  it 'RSC15l4 - CloudFront Server header triggers fallback via proxy',
     deviation: 'A CloudFront 4xx is not retried against a fallback host' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'http_request', 'pathContains' => '/time' },
        'action' => {
          'type' => 'http_respond',
          'status' => 403,
          'body' => { 'error' => { 'message' => 'Forbidden', 'code' => 40300, 'statusCode' => 403 } },
          'headers' => { 'Server' => 'CloudFront' }
        },
        'times' => 1,
        'comment' => 'RSC15l4: CloudFront 403 on first /time request'
      }]
    )

    client = proxy_rest_client(session, auth_callback: token_auth_callback(sandbox.key_str),
                                        fallback_hosts: ['localhost'])

    result = client.time

    # The request should succeed (retried on fallback after CloudFront error)
    expect(result).to be_a(Time)

    # Proxy event log shows at least two HTTP requests to /time
    log = session.get_log
    http_requests = http_requests_to(log, '/time')
    expect(http_requests.length).to be >= 2

    # First response was the injected 403 with CloudFront header
    http_responses = log.select { |event| event['type'] == 'http_response' }
    expect(http_responses[0]['status']).to eq(403)
  end

  # UTS: rest/proxy/RSC15l/unreachable-endpoint-error-0
  it 'RSC15l - Unreachable endpoint surfaces correct error (no proxy)' do
    # No proxy session needed for this test.

    # Pick a port that is not listening.
    port = non_listening_port

    # Use token auth via authCallback so the SDK can authenticate without contacting the
    # dead endpoint. The inner Rest client talks directly to the sandbox to obtain a token.
    client = sandbox_rest_client(auth_callback: token_auth_callback(sandbox.key_str),
                                 endpoint: 'localhost',
                                 port: port,
                                 tls: false,
                                 use_binary_protocol: false)

    expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      # The error is an ErrorInfo-like object with a statusCode or code (the exact
      # code/statusCode depends on the SDK's HTTP layer, but it must be present and
      # non-null so callers can programmatically handle it)
      expect(error).not_to be_nil
      expect(error.status.nil? && error.code.nil?).to be(false)
    }
  end

  # UTS: rest/proxy/RSC15l/connection-drop-fallback-1
  it 'RSC15l - Connection drop mid-response retried on fallback (http_drop)' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'http_request', 'pathContains' => '/time' },
        'action' => { 'type' => 'http_drop' },
        'times' => 1,
        'comment' => 'Drop TCP connection on first /time request (ECONNRESET)'
      }]
    )

    client = proxy_rest_client(session, auth_callback: token_auth_callback(sandbox.key_str),
                                        fallback_hosts: ['localhost'])

    result = client.time

    # The request should succeed (retried on fallback after connection drop)
    expect(result).to be_a(Time)

    # Proxy event log shows at least two HTTP requests to /time
    log = session.get_log
    http_requests = http_requests_to(log, '/time')
    expect(http_requests.length).to be >= 2
  end

  # UTS: rest/proxy/RSC15l/http-5xx-json-error-parsed-0
  it 'RSC15l - HTTP 5xx with JSON error body: error parsed correctly (http_respond 503)' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'http_request', 'pathContains' => '/time' },
        'action' => {
          'type' => 'http_respond',
          'status' => 503,
          'body' => { 'error' => { 'code' => 50300, 'statusCode' => 503, 'message' => 'Service temporarily unavailable' } }
        },
        'times' => 1,
        'comment' => 'Return 503 with JSON error body on first /time request'
      }]
    )

    # No fallbackHosts -- endpoint="localhost" disables fallback (REC2c2)
    client = proxy_rest_client(session, auth_callback: token_auth_callback(sandbox.key_str))

    expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      # The SDK parsed the error fields from the JSON response body
      expect(error.code).to eq(50300)
      expect(error.status).to eq(503)
      expect(error.message).to include('Service temporarily unavailable')
    }
  end

  # UTS: rest/proxy/RSC15l/http-5xx-no-json-synthesized-1
  it 'RSC15l - HTTP 5xx without JSON error body: error synthesized (http_respond 503)' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'http_request', 'pathContains' => '/time' },
        'action' => { 'type' => 'http_respond', 'status' => 503, 'body' => {} },
        'times' => 1,
        'comment' => 'Return 503 with empty JSON body (no error field) on first /time request'
      }]
    )

    # No fallbackHosts -- endpoint="localhost" disables fallback (REC2c2)
    client = proxy_rest_client(session, auth_callback: token_auth_callback(sandbox.key_str))

    expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      # The SDK synthesized an error from the HTTP status code
      expect(error.status).to eq(503)
    }
  end

  # UTS: rest/proxy/RSC15l/http-4xx-not-retried-0
  it 'RSC15l - HTTP 4xx with JSON error body: not retried, error parsed (http_respond 403)' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'http_request', 'pathContains' => '/time' },
        'action' => {
          'type' => 'http_respond',
          'status' => 403,
          'body' => { 'error' => { 'code' => 40300, 'statusCode' => 403, 'message' => 'Forbidden' } }
        },
        'times' => 1,
        'comment' => 'Return 403 with JSON error body on first /time request'
      }]
    )

    # Fallback hosts ARE configured -- but 403 should NOT trigger fallback
    client = proxy_rest_client(session, auth_callback: token_auth_callback(sandbox.key_str),
                                        fallback_hosts: ['localhost'])

    expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      # The SDK parsed the error fields from the JSON response body
      expect(error.code).to eq(40300)
      expect(error.status).to eq(403)
    }

    # Proxy event log shows exactly 1 HTTP request to /time (no fallback retry)
    log = session.get_log
    http_requests = http_requests_to(log, '/time')
    expect(http_requests.length).to eq(1)
  end

  # UTS: rest/proxy/RSL1k4/idempotent-retry-dedup-0
  it 'RSL1k4 - Idempotent publish retry deduplication' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'http_request', 'method' => 'POST', 'pathContains' => '/channels/' },
        'action' => {
          'type' => 'http_replace_response',
          'status' => 503,
          'body' => { 'error' => { 'code' => 50300, 'statusCode' => 503, 'message' => 'Service temporarily unavailable' } }
        },
        'times' => 1,
        'comment' => 'RSL1k4: Forward first publish to server, then return fake 503 to client'
      }]
    )

    # NOTE: the specification's token_auth_callback returns an Ably Token from
    # requestToken(), which the sandbox refuses from this server-package client with
    # 40167 (ably/specification#617). A JWT authCallback stands in: the test is about the
    # retry and its deduplication, not the token request.
    client = proxy_rest_client(session, auth_callback: jwt_auth_callback,
                                        fallback_hosts: ['localhost'],
                                        idempotent_rest_publishing: true)

    channel_name = "test-RSL1k4-idempotent-#{random_id}"
    channel = client.channels.get(channel_name)

    # Publish a message -- first attempt succeeds server-side but client sees 503,
    # SDK retries, server deduplicates the retry
    channel.publish('test', 'data')

    # The publish completed successfully (SDK retried after the fake 503)
    # No error thrown

    # Verify via history that only one copy of the message exists
    # (server deduplicated the retry based on the library-generated message id)
    history = channel.history
    matching = history.items.select { |message| message.name == 'test' && message.data == 'data' }
    expect(matching.length).to eq(1)

    # Proxy event log shows at least two POST requests to /channels/
    log = session.get_log
    http_requests = http_requests_to(log, '/channels/', method: 'POST')
    expect(http_requests.length).to be >= 2
  end
end
