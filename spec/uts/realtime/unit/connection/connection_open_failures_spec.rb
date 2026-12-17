# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/connection_open_failures_test.md in ably/specification.
#
# Spec points: RTN14, RTN14a, RTN14b, RTN14c, RTN14d, RTN14e, RTN14f, RTN14g

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/connection_open_failures' do
  # UTS: realtime/unit/RTN14a/invalid-key-failed-0
  it 'RTN14a - Invalid API key causes FAILED state' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        # WebSocket connects successfully
        conn.respond_with_success

        # But server immediately sends ERROR for invalid key and closes connection
        conn.send_to_client_and_close(
          action: :error,
          error: { code: 40_005, status_code: 400, message: 'Invalid key' }
        )
      end
    )

    client = realtime_client(mock_ws, key: 'invalid.key:secret', auto_connect: false)
    state_changes = record_state_changes(client.connection)

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTING state
    # NOTE: CONNECTING is transient here (the mock fails the attempt at once), so the test
    # waits for the recorded change to it (the record_state_changes listener above is added
    # for this).
    await_state_change(state_changes, :connecting)

    # Wait for FAILED state
    await_state(client.connection, :failed, timeout: 5)

    # Connection transitioned to FAILED
    expect(client.connection.state).to eq(:failed)

    # Error reason is set
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(40_005)
    expect(client.connection.error_reason.status_code).to eq(400)

    # Connection ID/key not set
    expect(client.connection.id).to be_nil
    expect(client.connection.key).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTN14b/token-error-with-renewal-0
  it 'RTN14b - Token error during connection with renewal',
     spec_error: 'asserts 2 token requests ("initial + renewal"), but a client with only a key uses basic auth ' \
                 '(RSA4), so it requests no token for its first connection attempt' do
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
          # First attempt: token error, close connection
          conn.send_to_client_and_close(
            action: :error,
            error: { code: 40_142, status_code: 401, message: 'Token expired' }
          )
        else
          # Second attempt: success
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
      end
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTED (should retry after token renewal)
    await_state(client.connection, :connected, timeout: 10)

    # Successfully connected after retry
    expect(client.connection.state).to eq(:connected)

    # Token was renewed
    expect(token_request_count).to eq(2) # Initial + renewal

    # Connection was attempted twice
    expect(connection_attempt_count).to eq(2)
    close_client(client)
  end

  # UTS: realtime/unit/RTN14b/token-renewal-fails-1
  it 'RTN14b - Token error during initial connection, renewal fails',
     spec_error: 'the mock sends ERROR on a connection attempt it never answers (no respond_with_success), ' \
                 'which mock_websocket.md gives no meaning to: the client never hears it' do
    call_count = 0
    auth_callback = lambda do |_params|
      call_count += 1
      if call_count == 1
        Ably::Models::TokenDetails.new(token: 'initial-token', expires: now_ms + 3_600_000)
      else
        raise Ably::Models::ErrorInfo.new(code: 40_171, statusCode: 401, message: 'Unable to renew token')
      end
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        # Always reject with token error
        conn.send_to_client(
          action: :error,
          error: { code: 40_142, status_code: 401, message: 'Token expired' }
        )
      end
    )

    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    state_changes = []
    client.connection.on { |change| state_changes << change }

    in_background { client.connect }
    await_state(client.connection, :disconnected)

    # Connection should be DISCONNECTED (not FAILED) per RTN14b
    expect(client.connection.state).to eq(:disconnected)

    # authCallback was called twice: once for initial token, once for renewal
    expect(call_count).to eq(2)

    # errorReason should reflect the renewal failure
    expect(client.connection.error_reason).not_to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RSA4a/token-error-no-renewal-0
  it 'RSA4a - Token error during connection without renewal' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client_and_close(
          action: :error,
          error: { code: 40_142, status_code: 401, message: 'Token expired' }
        )
      end
    )

    # Use token directly (no way to renew)
    client = realtime_client(mock_ws, token: 'expired_token_string', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for FAILED state (RSA4a2: no means to renew → FAILED)
    await_state(client.connection, :failed, timeout: 5)

    # Connection transitioned to FAILED (RSA4a2: not DISCONNECTED)
    expect(client.connection.state).to eq(:failed)

    # Error reason is set with 40171 (RSA4a2)
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(40_171)
    close_client(client)
  end

  # UTS: realtime/unit/RTN14c/connection-timeout-0
  it 'RTN14c - Connection timeout',
     spec_error: 'uses default options, so the timed-out attempt is retried at once against a fallback host ' \
                 '(RTN17f, RTN17j) and the client is still CONNECTING when the test looks for DISCONNECTED; ' \
                 'needs fallbackHosts: [], as ably/specification#573 proposes for RTN20b' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        # WebSocket connects but server never sends CONNECTED
        # (simulates unresponsive server)
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 1, # 1 second timeout
      auto_connect: false
    )

    enable_fake_timers

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTING state
    await_state(client.connection, :connecting)

    # Advance time past timeout
    advance_time(1100)

    # Should transition to DISCONNECTED (will retry)
    await_state(client.connection, :disconnected, timeout: 1)

    # Connection timed out
    expect(client.connection.state).to eq(:disconnected)

    # Error indicates timeout
    expect(client.connection.error_reason).not_to be_nil
    error_reason = client.connection.error_reason
    expect(error_reason.message.to_s.include?('timeout') || [50_003, 80_003].include?(error_reason.code)).to be(true)
    close_client(client)
  end

  # UTS: realtime/unit/RTN14d/retry-recoverable-failure-0
  it 'RTN14d - Retry after recoverable failure',
     spec_error: 'uses default options, so the refused attempt is retried at once against a fallback host ' \
                 '(RTN17f, RTN17j), which connects before the test looks for DISCONNECTED; needs ' \
                 'fallbackHosts: [], as ably/specification#573 proposes for RTN20b' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        if connection_attempt_count == 1
          # First attempt fails (network error)
          conn.respond_with_refused
        else
          # Second attempt succeeds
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
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      disconnected_retry_timeout: 1, # 1 second
      auto_connect: false
    )

    enable_fake_timers

    # Start connection
    in_background { client.connect }

    # Should transition to DISCONNECTED after first failure
    await_state(client.connection, :disconnected, timeout: 2)

    # Advance time to trigger retry
    advance_time(1100)

    # Should reconnect automatically
    await_state(client.connection, :connected, timeout: 5)

    # Successfully connected on retry
    expect(client.connection.state).to eq(:connected)

    # Two connection attempts were made
    expect(connection_attempt_count).to eq(2)
    close_client(client)
  end

  # UTS: realtime/unit/RTN14e/disconnected-to-suspended-0
  it 'RTN14e - DISCONNECTED to SUSPENDED after connectionStateTtl' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        # All connection attempts fail
        conn.respond_with_refused
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      disconnected_retry_timeout: 1, # Retry every 1 second
      auto_connect: false
    )

    enable_fake_timers

    # Start connection (will fail)
    in_background { client.connect }

    # Should transition to DISCONNECTED
    await_state(client.connection, :disconnected)

    # Advance time past the default connectionStateTtl (DF1a: 120 s)
    15.times do
      advance_time(10_000)
      break if client.connection.state == :suspended
    end

    # Should transition to SUSPENDED
    await_state(client.connection, :suspended)

    # Connection is SUSPENDED
    expect(client.connection.state).to eq(:suspended)

    # Error reason is set (indicates why suspended)
    expect(client.connection.error_reason).not_to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTN14f/suspended-retries-indefinitely-0
  it 'RTN14f - SUSPENDED state retries indefinitely',
     spec_error: 'awaits SUSPENDED without advancing time past connectionStateTtl (RTN14e: 120 s by default), ' \
                 'and the third attempt, 1 s in, succeeds, so the connection never becomes SUSPENDED' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        if connection_attempt_count < 3
          # First 2 attempts fail
          conn.respond_with_refused
        else
          # Third attempt succeeds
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
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      disconnected_retry_timeout: 0.5,
      suspended_retry_timeout: 1, # 1 second
      auto_connect: false
    )

    clock = enable_fake_timers

    # Start connection (will fail repeatedly)
    in_background { client.connect }

    # Wait for SUSPENDED state
    # (after initial failure + connectionStateTtl expiry)
    await_state(client.connection, :suspended)

    _recorded_suspended_time = clock.monotonic_ms

    # Advance time to trigger first SUSPENDED retry
    advance_time(1100)

    # Should attempt reconnection (but still fail)
    await_condition('connection_attempt_count >= 2') { connection_attempt_count >= 2 }

    # Advance time to trigger second SUSPENDED retry
    advance_time(1100)

    # Should reconnect successfully on third attempt
    await_state(client.connection, :connected, timeout: 5)

    # Successfully connected after multiple SUSPENDED retries
    expect(client.connection.state).to eq(:connected)

    # Multiple connection attempts were made from SUSPENDED state
    expect(connection_attempt_count).to be >= 3
    close_client(client)
  end

  # UTS: realtime/unit/RTN14g/error-empty-channel-failed-0
  it 'RTN14g - ERROR protocol message with empty channel' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client_and_close(
          action: :error,
          channel: nil, # Empty channel = connection-level error
          error: { code: 50_000, status_code: 500, message: 'Internal server error' }
        )
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for FAILED state
    await_state(client.connection, :failed, timeout: 5)

    # Connection transitioned to FAILED
    expect(client.connection.state).to eq(:failed)

    # Error reason is set from protocol message
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(50_000)
    expect(client.connection.error_reason.status_code).to eq(500)
    expect(client.connection.error_reason.message).to eq('Internal server error')
    close_client(client)
  end
end
