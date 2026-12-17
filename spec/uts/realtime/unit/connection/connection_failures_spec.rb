# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/connection_failures_test.md in ably/specification.
#
# Spec points: RTN14h, RTN15, RTN15a, RTN15b, RTN15c, RTN15d, RTN15e, RTN15h, RTN15j

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/connection_failures' do
  # UTS: realtime/unit/RTN15h1/token-error-no-renew-0
  it 'RTN15h1 - DISCONNECTED with token error, no means to renew',
     spec_error: 'asserts errorReason.code 40142, but RSA4a2 says a token error with no means to renew ' \
                 'fails the connection with 40171' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'connection-id',
          connection_key: 'connection-key',
          connection_details: {
            connection_key: 'connection-key',
            max_idle_interval: 15_000,
            connection_state_ttl: 120_000
          }
        )
      end
    )

    # Use token directly (no way to renew)
    client = realtime_client(mock_ws, token: 'some_token_string', auto_connect: false)

    # Connect successfully
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Get reference to the WebSocket connection
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data

    # Server sends DISCONNECTED with token error and closes connection
    ws_connection.send_to_client_and_close(
      action: :disconnected,
      error: { code: 40_142, status_code: 401, message: 'Token expired' }
    )

    # Should transition to FAILED (no means to renew)
    await_state(client.connection, :failed, timeout: 2)

    # Connection transitioned to FAILED
    expect(client.connection.state).to eq(:failed)

    # Error reason is set
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(40_142)
    expect(client.connection.error_reason.status_code).to eq(401)
    close_client(client)
  end

  # UTS: realtime/unit/RTN15h2/token-error-renew-success-0
  it 'RTN15h2 - DISCONNECTED with token error, renewable token',
     spec_error: 'asserts 2 token requests ("initial + renewal"), but a client with only a key uses basic auth ' \
                 '(RSA4), so it requests no token for its first connection' do
    token_request_count = 0
    connection_attempt_count = 0

    # Mock HTTP for token requests
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        if req.url.path.include?('/keys/')
          token_request_count += 1
          req.respond_with(200, {
            'token' => "renewed_token_#{token_request_count}",
            'keyName' => 'appId.keyId',
            'issued' => now_ms,
            'expires' => now_ms + 3_600_000,
            'capability' => '{"*":["*"]}'
          })
        end
      end
    )

    # Mock WebSocket
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success

        if connection_attempt_count == 1
          # First connection succeeds
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1',
            connection_key: 'key-1',
            connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        else
          # Resume after token renewal succeeds
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1', # Same ID = successful resume
            connection_key: 'key-1-renewed',
            connection_details: { connection_key: 'key-1-renewed', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        end
      end
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret', auto_connect: false)
    state_changes = record_state_changes(client.connection)

    # Connect successfully
    in_background { client.connect }
    await_state(client.connection, :connected)

    first_connection_id = client.connection.id
    first_connection_key = client.connection.key

    # Get WebSocket connection
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data

    # Server sends DISCONNECTED with token error and closes connection
    ws_connection.send_to_client_and_close(
      action: :disconnected,
      error: { code: 40_142, status_code: 401, message: 'Token expired' }
    )

    # Should transition to CONNECTING (to renew and resume)
    # NOTE: CONNECTING is transient here, so the test waits for the recorded change to it
    # (the record_state_changes listener above is added for this).
    await_state_change(state_changes, :connecting)

    # Should reconnect with renewed token
    await_state(client.connection, :connected, timeout: 5)

    # Successfully reconnected
    expect(client.connection.state).to eq(:connected)

    # Token was renewed
    expect(token_request_count).to eq(2) # Initial + renewal

    # Connection was resumed (same ID)
    expect(client.connection.id).to eq(first_connection_id)

    # Connection key was updated
    expect(client.connection.key).not_to eq(first_connection_key)
    expect(client.connection.key).to eq('key-1-renewed')
    close_client(client)
  end

  # UTS: realtime/unit/RTN15h2/token-error-renew-fails-1
  it 'RTN15h2 - DISCONNECTED with token error, renewal fails' do
    # Mock HTTP for token requests (returns error)
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        if req.url.path.include?('/keys/')
          req.respond_with(401, {
            'error' => { 'code' => 40_101, 'statusCode' => 401, 'message' => 'Invalid credentials' }
          })
        end
      end
    )

    # Mock WebSocket
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'connection-1',
          connection_key: 'key-1',
          connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
        )
      end
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret', auto_connect: false)
    state_changes = record_state_changes(client.connection)

    # Connect successfully
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Get WebSocket connection
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data

    # Server sends DISCONNECTED with token error and closes connection
    ws_connection.send_to_client_and_close(
      action: :disconnected,
      error: { code: 40_142, status_code: 401, message: 'Token expired' }
    )

    # Should transition to CONNECTING (to attempt renewal)
    # NOTE: CONNECTING is transient here, so the test waits for the recorded change to it
    # (the record_state_changes listener above is added for this).
    await_state_change(state_changes, :connecting)

    # Renewal fails, should transition to DISCONNECTED
    await_state(client.connection, :disconnected, timeout: 5)

    # Connection is DISCONNECTED (will retry later)
    expect(client.connection.state).to eq(:disconnected)

    # Error reason is set (from token renewal failure)
    expect(client.connection.error_reason).not_to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTN15h3/non-token-error-resume-0
  it 'RTN15h3 - DISCONNECTED with non-token error' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        if connection_attempt_count == 1
          # First connection succeeds
          conn.respond_with_success
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1',
            connection_key: 'key-1',
            connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        else
          # Resume succeeds
          conn.respond_with_success
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1', # Same ID = resumed
            connection_key: 'key-1',
            connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    state_changes = record_state_changes(client.connection)

    # Connect successfully
    in_background { client.connect }
    await_state(client.connection, :connected)

    original_connection_id = client.connection.id

    # Get WebSocket connection
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data

    # Server sends DISCONNECTED with non-token error and closes connection
    ws_connection.send_to_client_and_close(
      action: :disconnected,
      error: { code: 80_003, status_code: 503, message: 'Service unavailable' }
    )

    # Should transition to CONNECTING immediately (no token renewal)
    # NOTE: CONNECTING is transient here, so the test waits for the recorded change to it
    # (the record_state_changes listener above is added for this).
    await_state_change(state_changes, :connecting)

    # Should reconnect and resume
    await_state(client.connection, :connected, timeout: 5)

    # Successfully reconnected
    expect(client.connection.state).to eq(:connected)

    # Connection was resumed (same ID)
    expect(client.connection.id).to eq(original_connection_id)

    # Two connection attempts total
    expect(connection_attempt_count).to eq(2)

    # Second connection attempt included resume parameter
    # NOTE: the specification reads mock_ws.events[1].url, but events is the mock's whole
    # timeline, where index 1 is the first attempt's CONNECTION_SUCCESS. Read as the second
    # connection attempt.
    expect(mock_ws.connection_attempts[1].url.query_params['resume']).to eq('key-1')
    close_client(client)
  end

  # UTS: realtime/unit/RTN15j/error-empty-channel-failed-0
  it 'RTN15j - ERROR protocol message with empty channel' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'connection-id',
          connection_key: 'connection-key',
          connection_details: {
            connection_key: 'connection-key',
            max_idle_interval: 15_000,
            connection_state_ttl: 120_000
          }
        )
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Connect successfully
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Get WebSocket connection
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data

    # Server sends ERROR with empty channel (connection-level error) and closes connection
    ws_connection.send_to_client_and_close(
      action: :error,
      channel: nil, # Empty = connection-level error
      error: { code: 50_000, status_code: 500, message: 'Internal error' }
    )

    # Should transition to FAILED
    await_state(client.connection, :failed, timeout: 2)

    # Connection transitioned to FAILED
    expect(client.connection.state).to eq(:failed)

    # Error reason is set
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(50_000)
    expect(client.connection.error_reason.status_code).to eq(500)
    close_client(client)
  end

  # UTS: realtime/unit/RTN15a/unexpected-transport-disconnect-0
  it 'RTN15a - Unexpected transport disconnect' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        if connection_attempt_count == 1
          # First connection succeeds
          conn.respond_with_success
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1',
            connection_key: 'key-1',
            connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        else
          # Resume succeeds
          conn.respond_with_success
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1', # Same ID = resumed
            connection_key: 'key-1',
            connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    state_changes = record_state_changes(client.connection)

    # Connect successfully
    in_background { client.connect }
    await_state(client.connection, :connected)

    original_connection_id = client.connection.id

    # Get WebSocket connection
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data

    # Simulate unexpected disconnect (no protocol message)
    ws_connection.simulate_disconnect

    # NOTE: DISCONNECTED and CONNECTING are transient here (the reconnect is immediate and the
    # mock answers at once), so the test waits for the recorded changes to them (the
    # record_state_changes listener above is added for this).

    # Should transition to DISCONNECTED
    await_state_change(state_changes, :disconnected, timeout: 1)

    # Should automatically attempt reconnect
    await_state_change(state_changes, :connecting)

    # Should resume successfully
    await_state(client.connection, :connected, timeout: 5)

    # Successfully reconnected
    expect(client.connection.state).to eq(:connected)

    # Connection was resumed (same ID)
    expect(client.connection.id).to eq(original_connection_id)

    # Two connection attempts made
    expect(connection_attempt_count).to eq(2)
    close_client(client)
  end

  # UTS: realtime/unit/RTN15b/successful-resume-0
  it 'RTN15b, RTN15c6 - Successful resume' do
    connection_attempt_count = 0
    captured_connection_attempts = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        captured_connection_attempts << conn

        conn.respond_with_success

        if connection_attempt_count == 1
          # Initial connection
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1',
            connection_key: 'key-1',
            connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        else
          # Resume succeeds (same connectionId)
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1', # Same ID indicates successful resume
            connection_key: 'key-1-updated',
            connection_details: { connection_key: 'key-1-updated', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Initial connection
    in_background { client.connect }
    await_state(client.connection, :connected)

    original_connection_id = client.connection.id
    expect(original_connection_id).to eq('connection-1')

    # Force disconnect
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data
    ws_connection.simulate_disconnect

    # Wait for reconnection
    await_state(client.connection, :connected, timeout: 5)

    # Connection resumed (same ID)
    expect(client.connection.id).to eq('connection-1')

    # Connection key was updated (RTN15e)
    expect(client.connection.key).to eq('key-1-updated')

    # Second connection attempt included resume parameter (RTN15b1)
    expect(captured_connection_attempts[1].url.query_params['resume']).to eq('key-1')

    # Two connection attempts total
    expect(connection_attempt_count).to eq(2)
    close_client(client)
  end

  # UTS: realtime/unit/RTN15c7/failed-resume-new-id-0
  it 'RTN15c7 - Failed resume (new connectionId)' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        conn.respond_with_success

        if connection_attempt_count == 1
          # Initial connection
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1',
            connection_key: 'key-1',
            connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        else
          # Resume failed (new connectionId + error)
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-2', # Different ID = failed resume
            connection_key: 'key-2',
            error: { code: 80_008, status_code: 400, message: 'Unable to recover connection' },
            connection_details: { connection_key: 'key-2', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Initial connection
    in_background { client.connect }
    await_state(client.connection, :connected)

    original_connection_id = client.connection.id

    # Force disconnect
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data
    ws_connection.simulate_disconnect

    # Wait for reconnection
    await_state(client.connection, :connected, timeout: 5)

    # New connection (different ID)
    expect(client.connection.id).to eq('connection-2')
    expect(client.connection.id).not_to eq(original_connection_id)

    # Connection key updated
    expect(client.connection.key).to eq('key-2')

    # Error reason set (indicates why resume failed)
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80_008)

    # Connection is still CONNECTED (despite error)
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTN15e/connection-key-updated-0
  it 'RTN15e - Connection key updated on resume' do
    # NOTE: the specification has no test body of its own: it says this is covered by the
    # RTN15b, RTN15c6 test and gives only the key assertion. That test's setup and steps are
    # repeated here so the assertion has something to run against.
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        conn.respond_with_success

        if connection_attempt_count == 1
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1',
            connection_key: 'key-1',
            connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        else
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1',
            connection_key: 'key-1-updated',
            connection_details: { connection_key: 'key-1-updated', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data
    ws_connection.simulate_disconnect

    await_state(client.connection, :connected, timeout: 5)

    expect(client.connection.key).to eq('key-1-updated')
    close_client(client)
  end

  # UTS: realtime/unit/RTN14h/resume-after-ttl-0
  it 'RTN14h - Reconnection attempts still resume after connectionStateTtl' do
    connection_attempt_count = 0
    captured_connection_attempts = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        captured_connection_attempts << conn

        if connection_attempt_count == 1
          # Initial connection succeeds
          conn.respond_with_success
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1',
            connection_key: 'key-1',
            connection_details: {
              connection_key: 'key-1',
              max_idle_interval: 15_000,
              connection_state_ttl: 5000 # 5 seconds TTL
            }
          )
        else
          # All reconnection attempts fail, so the connection stays suspended
          conn.respond_with_refused
        end
      end
    )

    # NOTE: the specification gives this mock no onConnectionAttempt handler; this harness
    # needs one to let the request through, so it lets each connection succeed.
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, 'yes') } # Connectivity check
    )

    client = realtime_client(
      mock_ws,
      mock_http: mock_http,
      key: 'appId.keyId:keySecret',
      disconnected_retry_timeout: 1,
      suspended_retry_timeout: 2,
      auto_connect: false,
      fallback_hosts: []
    )

    enable_fake_timers

    # Record all state changes
    state_changes = []
    client.connection.on { |change| state_changes << change.current }

    # Initial connection
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Force disconnect - triggers immediate reconnect per RTN15a
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data
    ws_connection.simulate_disconnect

    # Reconnection attempts keep failing (connection refused).
    # Advance time well past the connectionStateTtl so the connection becomes
    # suspended and then keeps attempting to reconnect.
    # TTL is 5000ms, disconnectedRetryTimeout is 1000ms,
    # suspendedRetryTimeout is 2000ms.
    15.times { advance_time(2500) }

    # Verify the connection became suspended
    expect(state_changes).to include(:suspended)

    # RTN14h: every reconnection attempt after the first should still attempt a
    # resume, carrying the original connectionKey, even those made after the TTL
    # expired and the connection became suspended.
    reconnect_attempts = captured_connection_attempts[1..-1]
    expect(reconnect_attempts.length).to be > 0
    reconnect_attempts.each do |attempt|
      expect(attempt.url.query_params['resume']).to eq('key-1')
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN15c5/token-error-during-resume-0
  it 'RTN15c5 - ERROR with token error during resume',
     spec_error: 'asserts 2 token requests ("initial + renewal"), but a client with only a key uses basic auth ' \
                 '(RSA4), so it requests no token for its first connection' do
    token_request_count = 0
    connection_attempt_count = 0

    # Mock HTTP for token requests
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        if req.url.path.include?('/keys/')
          token_request_count += 1
          req.respond_with(200, {
            'token' => 'renewed_token',
            'keyName' => 'appId.keyId',
            'issued' => now_ms,
            'expires' => now_ms + 3_600_000,
            'capability' => '{"*":["*"]}'
          })
        end
      end
    )

    # Mock WebSocket
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        conn.respond_with_success

        if connection_attempt_count == 1
          # Initial connection
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1',
            connection_key: 'key-1',
            connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        elsif connection_attempt_count == 2
          # Resume attempt fails with token error
          conn.send_to_client(
            action: :error,
            error: { code: 40_142, status_code: 401, message: 'Token expired' }
          )
        else
          # Retry with renewed token succeeds
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-2',
            connection_key: 'key-2',
            connection_details: { connection_key: 'key-2', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        end
      end
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret', auto_connect: false)

    # Initial connection
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Force disconnect (will trigger resume attempt)
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data
    ws_connection.simulate_disconnect

    # Wait for final CONNECTED (after token renewal)
    await_state(client.connection, :connected, timeout: 10)

    # Successfully reconnected after token renewal
    expect(client.connection.state).to eq(:connected)

    # Token was renewed
    expect(token_request_count).to eq(2) # Initial + renewal

    # Three connection attempts (initial, failed resume, retry with new token)
    expect(connection_attempt_count).to eq(3)
    close_client(client)
  end

  # UTS: realtime/unit/RTN15c4/fatal-error-during-resume-0
  it 'RTN15c4 - ERROR with fatal error during resume' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        conn.respond_with_success

        if connection_attempt_count == 1
          # Initial connection
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-1',
            connection_key: 'key-1',
            connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        else
          # Resume attempt fails with fatal error
          conn.send_to_client(
            action: :error,
            error: { code: 50_000, status_code: 500, message: 'Internal server error' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Initial connection
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Force disconnect (will trigger resume attempt)
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data
    ws_connection.simulate_disconnect

    # Wait for FAILED state
    await_state(client.connection, :failed, timeout: 5)

    # Connection transitioned to FAILED
    expect(client.connection.state).to eq(:failed)

    # Error reason is set
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(50_000)

    # Only two connection attempts (no retry after fatal error)
    expect(connection_attempt_count).to eq(2)
    close_client(client)
  end
end
