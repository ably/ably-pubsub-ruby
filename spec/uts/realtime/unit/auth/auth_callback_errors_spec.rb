# frozen_string_literal: true

# Derived from uts/realtime/unit/auth/auth_callback_errors_test.md in ably/specification.
#
# Spec points: RSA4c, RSA4c2, RSA4c3, RSA4d, RSA4e, RSA4f
#
# The specification's THROW ErrorInfo(...) inside an authCallback raises an
# Ably::Models::ErrorInfo, which is an Ably exception in ably-ruby; THROW Error(...) raises
# a plain RuntimeError.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/auth/auth_callback_errors' do
  # The CONNECTED message every test in this file answers a connection attempt with.
  def connected_reply
    {
      action: :connected,
      connection_id: 'connection-id',
      connection_key: 'connection-key',
      connection_details: {
        connection_key: 'connection-key',
        max_idle_interval: 15_000,
        connection_state_ttl: 120_000
      }
    }
  end

  # UTS: realtime/unit/RSA4c2/callback-error-connecting-disconnected-0
  it 'RSA4c2 - authCallback error during CONNECTING transitions to DISCONNECTED' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      if auth_callback_count == 1
        raise Ably::Models::ErrorInfo.new(code: 50000, statusCode: 500, message: 'Auth server unavailable')
      end

      Ably::Models::TokenDetails.new(token: "valid-token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false, use_binary_protocol: false)

    state_changes = []
    client.connection.on { |change| state_changes << change }

    in_background { client.connect }

    # authCallback fails on first attempt — connection should go to DISCONNECTED
    await_state(client.connection, :disconnected, timeout: 5)

    # RSA4c2: Connection transitioned to DISCONNECTED (not FAILED — it's retriable)
    expect(client.connection.state).to eq(:disconnected)

    # RSA4c2: errorReason has code 80019 wrapping the underlying cause
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80019)
    expect(client.connection.error_reason.status_code).to eq(401)

    # RSA4c2: cause is set to the underlying error from authCallback
    expect(client.connection.error_reason.cause).not_to be_nil
    expect(client.connection.error_reason.cause.code).to eq(50000)

    # State change event carries the same error
    disconnected_changes = state_changes.select { |c| c.current == :disconnected }
    expect(disconnected_changes.length).to be >= 1
    expect(disconnected_changes[0].reason).not_to be_nil
    expect(disconnected_changes[0].reason.code).to eq(80019)

    close_client(client)
  end

  # UTS: realtime/unit/RSA4c2/callback-timeout-connecting-disconnected-1
  it 'RSA4c2 - authCallback timeout during CONNECTING transitions to DISCONNECTED' do
    enable_fake_timers

    # The specification's NEVER_RESOLVING_FUTURE: the callback blocks for good. Its thread
    # is stopped when the test ends.
    never = Queue.new
    auth_callback = ->(_params) { never.pop }

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(
      mock_ws,
      auth_callback: auth_callback,
      realtime_request_timeout: 10,
      auto_connect: false,
      use_binary_protocol: false
    )

    state_changes = []
    client.connection.on { |change| state_changes << change }

    in_background { client.connect }

    # NOTE: not in the specification. connect runs on another thread here, so the test waits
    # until the connection is CONNECTING (and the auth timeout is scheduled) before it
    # advances time; otherwise the advance could run before the attempt starts.
    await_state(client.connection, :connecting)

    # Advance time past realtimeRequestTimeout
    advance_time(11_000)

    await_state(client.connection, :disconnected, timeout: 5)

    # RSA4c2: Connection transitioned to DISCONNECTED
    expect(client.connection.state).to eq(:disconnected)

    # RSA4c2: errorReason has code 80019
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80019)
    expect(client.connection.error_reason.status_code).to eq(401)

    close_client(client)
  end

  # UTS: realtime/unit/RSA4c3/callback-error-connected-stays-0
  it 'RSA4c3 - authCallback error while CONNECTED leaves connection CONNECTED',
     spec_error: 'asserts errorReason stays null, but RSA4c1 in features.md sets it to an 80019 ErrorInfo' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      # First call succeeds (initial connection)
      if auth_callback_count == 1
        Ably::Models::TokenDetails.new(token: 'initial-token', expires: now_ms + 3_600_000)
      else
        # Subsequent calls fail (reauth triggered by server)
        raise Ably::Models::ErrorInfo.new(code: 50000, statusCode: 500, message: 'Auth server unavailable')
      end
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Record state changes from this point
    state_changes = []
    client.connection.on { |change| state_changes << change }

    # Server requests re-authentication (RTN22)
    mock_ws.active_connection.send_to_client(action: :auth)

    # Allow time for auth callback failure to propagate
    await_condition('authCallback to be called twice', timeout: 5) { auth_callback_count >= 2 }
    # NOTE: the count rises before the callback raises, so the test also lets the failure
    # reach the client before it asserts that nothing happened.
    process_pending_events

    # RSA4c3: Connection remains CONNECTED
    expect(client.connection.state).to eq(:connected)

    # No state changes at all — the auth failure is silently swallowed
    expect(state_changes.length).to eq(0)

    # errorReason is NOT set — the connection is healthy, the existing token is
    # still valid, and there is no state change to associate the error with
    expect(client.connection.error_reason).to be_nil

    close_client(client)
  end

  # UTS: realtime/unit/RSA4d/callback-403-connecting-failed-0
  it 'RSA4d - authCallback returns 403 error during CONNECTING transitions to FAILED' do
    connection_attempted = false

    auth_callback = lambda do |_params|
      raise Ably::Models::ErrorInfo.new(code: 40300, statusCode: 403, message: 'Account disabled')
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempted = true
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false, use_binary_protocol: false)

    state_changes = []
    client.connection.on { |change| state_changes << change }

    in_background { client.connect }

    # authCallback returns 403 — connection should go directly to FAILED
    await_state(client.connection, :failed, timeout: 5)

    # RSA4d: Connection went to FAILED (not DISCONNECTED)
    expect(client.connection.state).to eq(:failed)

    # No WebSocket connection was attempted (auth failed before transport)
    expect(connection_attempted).to be(false)

    # RSA4d: ErrorInfo has code 80019 and statusCode 403
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80019)
    expect(client.connection.error_reason.status_code).to eq(403)

    # Cause is the original 403 error
    expect(client.connection.error_reason.cause).not_to be_nil
    expect(client.connection.error_reason.cause.code).to eq(40300)
    expect(client.connection.error_reason.cause.status_code).to eq(403)

    # State change event carries the error
    failed_changes = state_changes.select { |c| c.current == :failed }
    expect(failed_changes.length).to eq(1)
    expect(failed_changes[0].reason).not_to be_nil
    expect(failed_changes[0].reason.code).to eq(80019)
    expect(failed_changes[0].reason.status_code).to eq(403)

    # No DISCONNECTED state was reached (went directly to FAILED)
    disconnected_changes = state_changes.select { |c| c.current == :disconnected }
    expect(disconnected_changes.length).to eq(0)

    close_client(client)
  end

  # UTS: realtime/unit/RSA4d/callback-403-reauth-failed-1
  it 'RSA4d - authCallback 403 during RTN22 reauth transitions CONNECTED to FAILED' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      # First call succeeds (initial connection)
      if auth_callback_count == 1
        Ably::Models::TokenDetails.new(token: 'initial-token', expires: now_ms + 3_600_000)
      else
        # Reauth fails with 403
        raise Ably::Models::ErrorInfo.new(code: 40300, statusCode: 403, message: 'Account suspended')
      end
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Server requests re-authentication (RTN22)
    mock_ws.active_connection.send_to_client(action: :auth)

    # authCallback returns 403 — connection should go to FAILED
    await_state(client.connection, :failed, timeout: 5)

    # RSA4d: FAILED with code 80019 and statusCode 403
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80019)
    expect(client.connection.error_reason.status_code).to eq(403)
    expect(client.connection.error_reason.cause).not_to be_nil
    expect(client.connection.error_reason.cause.code).to eq(40300)

    close_client(client)
  end

  # UTS: realtime/unit/RSA4f/callback-invalid-type-format-0
  it 'RSA4f - authCallback returns invalid type treated as invalid format error' do
    # Return an invalid type — an integer is not a valid token format
    auth_callback = ->(_params) { 12345 }

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }

    # Invalid format from authCallback — connection should go to DISCONNECTED
    await_state(client.connection, :disconnected, timeout: 5)

    # RSA4c2: Connection transitioned to DISCONNECTED
    expect(client.connection.state).to eq(:disconnected)

    # RSA4c2: errorReason has code 80019
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80019)
    expect(client.connection.error_reason.status_code).to eq(401)

    close_client(client)
  end

  # UTS: realtime/unit/RSA4f/callback-oversized-token-format-1
  it 'RSA4f - authCallback returns token string exceeding 128KiB treated as invalid format' do
    # Generate a token string larger than 128KiB (131072 bytes)
    oversized_token = 'x' * 131_073

    auth_callback = ->(_params) { oversized_token }

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }

    # Oversized token — connection should go to DISCONNECTED
    await_state(client.connection, :disconnected, timeout: 5)

    # RSA4c2: Connection transitioned to DISCONNECTED
    expect(client.connection.state).to eq(:disconnected)

    # RSA4c2: errorReason has code 80019
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80019)
    expect(client.connection.error_reason.status_code).to eq(401)

    close_client(client)
  end

  # UTS: realtime/unit/RSA4e/rest-callback-error-40170-0
  it 'RSA4e - REST authCallback error produces error with code 40170' do
    # Generic error — not an explicit ErrorInfo from Ably
    auth_callback = ->(_params) { raise 'Network failure connecting to auth server' }

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, []) }
    )
    client = rest_client(mock_http, auth_callback: auth_callback, use_binary_protocol: false)

    # Attempt a REST request that requires authentication
    channel = client.channels.get('test-channel')
    expect { channel.status }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      # RSA4e: Error has code 40170 and statusCode 401
      expect(error.code).to eq(40170)
      expect(error.status).to eq(401)

      # Error message should be descriptive
      expect(error.message).not_to be_nil
      expect(error.message.length).to be > 0
    }
  end
end
