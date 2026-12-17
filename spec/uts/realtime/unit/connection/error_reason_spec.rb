# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/error_reason_test.md in ably/specification.
#
# Spec points: RTN25

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/error_reason' do
  # UTS: realtime/unit/RTN25/error-reason-on-failed-0
  it 'RTN25 - errorReason set on connection errors' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client_and_close(
          action: :error,
          error: { code: 40_005, status_code: 400, message: 'Invalid API key' }
        )
      end
    )

    client = realtime_client(mock_ws, key: 'invalid.key:secret', auto_connect: false)

    # Initially errorReason should be null
    expect(client.connection.error_reason).to be_nil

    # Start connection
    in_background { client.connect }

    # Wait for FAILED state
    await_state(client.connection, :failed, timeout: 5)

    # errorReason is set with error details
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(40_005)
    expect(client.connection.error_reason.status_code).to eq(400)
    expect(client.connection.error_reason.message).to eq('Invalid API key')
    close_client(client)
  end

  # UTS: realtime/unit/RTN25/error-reason-disconnected-1
  it 'RTN25 - errorReason on DISCONNECTED state (RTN14e)' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        # Connection attempt fails
        conn.respond_with_refused
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for DISCONNECTED state
    # NOTE: the specification gives no fallbackHosts and no mock HTTP client, so after the
    # refused attempt to the primary domain the client makes a real connectivity check
    # (RTN17j) and tries the default fallback hosts, all refused, before DISCONNECTED.
    await_state(client.connection, :disconnected, timeout: 5)

    # errorReason is set
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.message).not_to be_nil

    # Error indicates connection failure
    # (Exact error code/message depends on implementation)
    close_client(client)
  end

  # UTS: realtime/unit/RTN25/error-reason-suspended-2
  it 'RTN25 - errorReason on SUSPENDED state (RTN14e)' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        # All connection attempts fail
        conn.respond_with_refused
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', disconnected_retry_timeout: 0.5, auto_connect: false)

    enable_fake_timers

    # Start connection (will fail)
    in_background { client.connect }

    # Wait for DISCONNECTED state
    await_state(client.connection, :disconnected)

    # Advance time past the default connectionStateTtl (DF1a: 120 s)
    15.times do
      advance_time(10_000)
      break if client.connection.state == :suspended
    end

    # Wait for SUSPENDED state
    await_state(client.connection, :suspended)

    # errorReason is set and indicates suspension
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.message).not_to be_nil

    # Error should indicate timeout or suspension reason
    # (Exact error code/message depends on implementation)
    close_client(client)
  end

  # UTS: realtime/unit/RTN25/error-reason-token-error-3
  it 'RTN25 - errorReason on token errors (RTN14b, RSA4a)' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client_and_close(
          action: :error,
          error: { code: 40_142, status_code: 401, message: 'Token expired' }
        )
      end
    )

    # Use token directly (no way to renew): RSA4a applies
    client = realtime_client(mock_ws, token: 'expired_token', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Per RSA4a2: no means to renew, so FAILED state
    await_state(client.connection, :failed, timeout: 5)

    # errorReason should indicate no means to renew (RSA4a2: error code 40171)
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(40_171)
    close_client(client)
  end

  # UTS: realtime/unit/RTN25/error-reason-cleared-on-connect-4
  it 'RTN25 - errorReason cleared on successful connection',
     spec_error: 'the refused first attempt goes on to a default fallback host (RTN17f, RTN17j), which succeeds, ' \
                 'so the client never reaches DISCONNECTED; the test lacks fallbackHosts: []' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        if connection_attempt_count == 1
          # First attempt fails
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

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', disconnected_retry_timeout: 0.1, auto_connect: false)

    enable_fake_timers

    # Start connection (will fail initially)
    in_background { client.connect }

    # Wait for DISCONNECTED state
    await_state(client.connection, :disconnected, timeout: 5)

    # errorReason should be set after failure
    expect(client.connection.error_reason).not_to be_nil
    failure_error = client.connection.error_reason # unused, as in the specification

    # Advance time to trigger retry
    advance_time(150)

    # Wait for CONNECTED state
    await_state(client.connection, :connected, timeout: 5)

    # errorReason should be cleared after successful connection
    # NOTE: the specification offers two outcomes, (A) errorReason cleared or (B) kept
    # but irrelevant, and asserts only A, as this test does. RTN25 itself doesn't
    # require clearing; only RTN11d clears errorReason, on connect from CLOSED or FAILED.
    expect(client.connection.error_reason).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTN25/error-reason-protocol-error-5
  it 'RTN25 - errorReason on protocol-level ERROR message (RTN14g)' do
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

    # errorReason is set from ERROR protocol message
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(50_000)
    expect(client.connection.error_reason.status_code).to eq(500)
    expect(client.connection.error_reason.message).to eq('Internal server error')
    close_client(client)
  end

  # UTS: realtime/unit/RTN25/error-reason-in-state-change-6
  it 'RTN25 - errorReason propagated to ConnectionStateChange events' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client_and_close(
          action: :error,
          error: { code: 40_003, status_code: 400, message: 'Access token invalid' }
        )
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Track state changes
    state_changes = []

    client.connection.on(:failed) do |change|
      state_changes << change
    end

    # Start connection
    in_background { client.connect }

    # Wait for FAILED state
    await_state(client.connection, :failed, timeout: 5)

    # State change event was emitted
    expect(state_changes.length).to eq(1)

    change = state_changes[0]

    # State change has reason populated
    expect(change.reason).not_to be_nil
    expect(change.reason.code).to eq(40_003)
    expect(change.reason.status_code).to eq(400)
    expect(change.reason.message).to eq('Access token invalid')

    # Connection errorReason matches state change reason
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(change.reason.code)
    expect(client.connection.error_reason.message).to eq(change.reason.message)
    close_client(client)
  end
end
