# frozen_string_literal: true

# Derived from uts/realtime/unit/auth/connection_auth_test.md in ably/specification.
#
# Spec points: RTN2e, RTN27b, RSA4, RSA4c, RSA4c1, RSA4c2, RSA4c3, RSA4d, RSA8d, RSA12a
#
# The specification's THROW ErrorInfo(...) inside an authCallback raises an
# Ably::Models::ErrorInfo, which is an Ably exception in ably-ruby; THROW Error(...) raises
# a plain RuntimeError. Its current_time() is the monotonic clock.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/auth/connection_auth' do
  # The CONNECTED message most tests in this file answer a connection attempt with.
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

  def current_time
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  # UTS: realtime/unit/RTN2e/token-before-websocket-0
  it 'RTN2e/RTN27b - Token obtained before WebSocket connection' do
    callback_invoked = false
    callback_invoked_time = nil
    connection_attempt_time = nil
    captured_ws_url = nil

    auth_callback = lambda do |_params|
      callback_invoked = true
      callback_invoked_time = current_time
      Ably::Models::TokenDetails.new(token: 'callback-provided-token', expires: now_ms + 3_600_000)
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_time = current_time
        captured_ws_url = conn.url

        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )

    # Client with authCallback but NO existing token
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTED state
    await_state(client.connection, :connected, timeout: 5)

    # authCallback was invoked
    expect(callback_invoked).to be(true)

    # authCallback was invoked BEFORE WebSocket connection attempt
    expect(callback_invoked_time).to be < connection_attempt_time

    # WebSocket URL contains the token from authCallback
    expect(captured_ws_url.query_params['accessToken']).to eq('callback-provided-token')

    # WebSocket URL does NOT contain a key parameter (using token auth, not basic auth)
    expect(captured_ws_url.query_params['key']).to be_nil

    # Connection succeeded
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTN2e/callback-error-prevents-connect-1
  it 'RTN2e/RTN27b - authCallback error prevents connection attempt' do
    connection_attempted = false

    auth_callback = ->(_params) { raise 'Auth callback failed' }

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempted = true
        conn.respond_with_success
        conn.send_to_client(action: :connected, connection_id: 'connection-id', connection_key: 'connection-key')
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for DISCONNECTED or FAILED state
    await_state(client.connection, :disconnected, :failed, timeout: 5)

    # No WebSocket connection was attempted
    expect(connection_attempted).to be(false)

    # Error reason is set
    error_reason = client.connection.error_reason
    expect(error_reason).not_to be_nil
    expect(error_reason.status_code == 401 || error_reason.code == 40170).to be(true)
    close_client(client)
  end

  # UTS: realtime/unit/RTN2e/callback-params-include-clientid-2
  it 'RTN2e - authCallback TokenParams include clientId' do
    received_params = nil

    auth_callback = lambda do |params|
      received_params = params
      Ably::Models::TokenDetails.new(token: 'token-for-client', expires: now_ms + 3_600_000, clientId: 'my-client-id')
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(action: :connected, connection_id: 'connection-id', connection_key: 'connection-key')
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, client_id: 'my-client-id', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTED state
    await_state(client.connection, :connected, timeout: 5)

    # authCallback received TokenParams with clientId
    expect(received_params).not_to be_nil
    expect(received_params[:client_id]).to eq('my-client-id')
    close_client(client)
  end

  # UTS: realtime/unit/RTN2e/reuse-valid-token-3
  it 'RTN2e - Multiple connections reuse valid token' do
    callback_count = 0

    auth_callback = lambda do |_params|
      callback_count += 1
      # Valid for 1 hour
      Ably::Models::TokenDetails.new(token: 'reusable-token', expires: now_ms + 3_600_000)
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(action: :connected, connection_id: 'connection-id', connection_key: 'connection-key')
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    # First connection
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Disconnect
    # NOTE: the specification calls client.close() and waits for CLOSED, but its mock never
    # answers the CLOSE, so the client would only reach CLOSED after its own
    # realtimeRequestTimeout (RTN12b), longer than any await allows. close_client closes and
    # waits for CLOSED with the mock answering the CLOSE as a server would.
    close_client(client)
    expect(client.connection.state).to eq(:closed)

    # Second connection
    in_background { client.connect }
    await_state(client.connection, :connected)

    # authCallback was only invoked once (token was reused)
    expect(callback_count).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RSA4c2/callback-error-causes-disconnected-0
  it 'RSA4c2 - authCallback error during CONNECTING causes DISCONNECTED' do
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
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }

    # authCallback fails on first attempt — connection should go to DISCONNECTED
    await_state(client.connection, :disconnected, timeout: 5)

    # RSA4c1: errorReason has code 80019 wrapping the underlying cause
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80019)
    expect(client.connection.error_reason.status_code).to eq(401)
    expect(client.connection.error_reason.cause).not_to be_nil
    expect(client.connection.error_reason.cause.code).to eq(50000)
    close_client(client)
  end

  # UTS: realtime/unit/RSA4c3/callback-error-stays-connected-0
  it 'RSA4c3 - authCallback error while CONNECTED leaves connection CONNECTED' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      # First call succeeds (initial connection)
      if auth_callback_count == 1
        Ably::Models::TokenDetails.new(token: 'initial-token', expires: now_ms + 3_600_000)
      else
        # Subsequent calls fail (reauth)
        raise Ably::Models::ErrorInfo.new(code: 50000, statusCode: 500, message: 'Auth server unavailable')
      end
    end

    # NOTE: the specification also declares captured_auth_messages here and never uses it,
    # so it is left out.

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Record state changes
    state_changes = []
    client.connection.on { |change| state_changes << change }

    # Server requests re-authentication (RTN22)
    mock_ws.active_connection.send_to_client(action: :auth)

    # Wait for errorReason to be set (auth failure propagates asynchronously)
    await_condition('connection errorReason to be set', timeout: 5) { client.connection.error_reason }

    # RSA4c3: Connection remains CONNECTED
    expect(client.connection.state).to eq(:connected)

    # No state transitions away from connected occurred
    non_connected_changes = state_changes.reject { |c| c.current == :connected }
    expect(non_connected_changes.length).to eq(0)

    # RSA4c1: errorReason has code 80019 wrapping the underlying cause
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80019)
    expect(client.connection.error_reason.status_code).to eq(401)
    expect(client.connection.error_reason.cause).not_to be_nil
    expect(client.connection.error_reason.cause.code).to eq(50000)

    close_client(client)
  end

  # UTS: realtime/unit/RSA4d/callback-403-causes-failed-0
  it 'RSA4d - authCallback 403 error causes FAILED' do
    auth_callback = lambda do |_params|
      raise Ably::Models::ErrorInfo.new(code: 40300, statusCode: 403, message: 'Account disabled')
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }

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

  # UTS: realtime/unit/RSA4d/callback-403-reauth-causes-failed-1
  it 'RSA4d - authCallback 403 during RTN22 reauth causes FAILED' do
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
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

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
end
