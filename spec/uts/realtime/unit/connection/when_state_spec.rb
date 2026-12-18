# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/when_state_test.md in ably/specification.
#
# Spec points: RTN26, RTN26a, RTN26b

require 'uts/uts_helper'

# NOTE: Connection#whenState is translated as connection.when_state(state) { |change| ... }.
# The API proposal drops 2.x's once_or_if, which played this part, and names no
# replacement, so when_state needs an API decision.
RSpec.describe 'UTS realtime/unit/connection/when_state' do
  def connected_mock_websocket
    UTS::MockWebSocket.new(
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
  end

  # UTS: realtime/unit/RTN26a/immediate-callback-current-state-0
  it 'RTN26a - whenState calls listener immediately if already in state' do
    mock_ws = connected_mock_websocket

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTED state
    await_state(client.connection, :connected, timeout: 5)

    # Now call whenState for the current state
    callback_invoked = false
    callback_arg = :undefined

    client.connection.when_state(:connected) do |change|
      callback_invoked = true
      callback_arg = change
    end

    # Callback should be invoked synchronously or very quickly
    # NOTE: the specification waits 50ms of real time; processing pending events lets
    # the listener run.
    process_pending_events

    # Callback was invoked immediately
    expect(callback_invoked).to be(true)

    # Callback was invoked with null argument (not a StateChange object)
    expect(callback_arg).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTN26b/deferred-callback-future-state-0
  it 'RTN26b - whenState waits for state if not already in it' do
    mock_ws = connected_mock_websocket

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Connection is in INITIALIZED state
    expect(client.connection.state).to eq(:initialized)

    # Set up whenState before connecting
    callback_invoked = false
    callback_arg = :undefined

    client.connection.when_state(:connected) do |change|
      callback_invoked = true
      callback_arg = change
    end

    # Callback should not be invoked yet
    expect(callback_invoked).to be(false)

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTED state
    await_state(client.connection, :connected, timeout: 5)

    # Give callback a moment to execute
    # NOTE: the specification waits 50ms of real time; processing pending events is
    # enough.
    process_pending_events

    # Callback was invoked after state transition
    expect(callback_invoked).to be(true)

    # Callback was invoked with a ConnectionStateChange object (not null)
    expect(callback_arg).not_to be_nil
    expect(%i[initialized connecting].any? { |state| callback_arg.previous == state }).to be(true)
    expect(callback_arg.current).to eq(:connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTN26b/fires-only-once-1
  it 'RTN26b - whenState only fires once' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        if connection_attempt_count == 1
          # First attempt: connect then disconnect
          conn.respond_with_success
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-id-1',
            connection_key: 'connection-key-1',
            connection_details: {
              connection_key: 'connection-key-1',
              max_idle_interval: 15_000,
              connection_state_ttl: 120_000
            }
          )
        else
          # Second attempt: connect again
          conn.respond_with_success
          conn.send_to_client(
            action: :connected,
            connection_id: 'connection-id-2',
            connection_key: 'connection-key-2',
            connection_details: {
              connection_key: 'connection-key-2',
              max_idle_interval: 15_000,
              connection_state_ttl: 120_000
            }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', disconnected_retry_timeout: 0.1, auto_connect: false)
    # NOTE: not in the specification; recorded so the transient DISCONNECTED below can be
    # awaited.
    state_changes = record_state_changes(client.connection)

    enable_fake_timers

    # Set up whenState listener
    callback_count = 0

    client.connection.when_state(:connected) do |_change|
      callback_count += 1
    end

    # Start connection
    in_background { client.connect }

    # Wait for first CONNECTED
    await_state(client.connection, :connected, timeout: 5)

    # NOTE: WAIT(50), a real delay: processing pending events is enough.
    process_pending_events

    # Verify callback was invoked once
    expect(callback_count).to eq(1)

    # Force a disconnection
    mock_ws.active_connection.close

    # Wait for DISCONNECTED
    # NOTE: AWAIT_STATE disconnected. RTN15a/RTN15h3 make the client reconnect at once,
    # not after disconnectedRetryTimeout as this test assumes, so DISCONNECTED may pass
    # straight through; the test waits for it in the recorded changes instead.
    await_condition('DISCONNECTED', timeout: 2) { state_changes.any? { |change| change.current == :disconnected } }

    # Advance time to trigger reconnection
    advance_time(150)

    # Wait for second CONNECTED
    await_state(client.connection, :connected, timeout: 5)

    # NOTE: WAIT(50), a real delay: processing pending events is enough.
    process_pending_events

    # Callback was still only invoked once (not again on reconnection)
    expect(callback_count).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN26a/multiple-whenstate-calls-1
  it 'RTN26a - Multiple whenState calls' do
    mock_ws = connected_mock_websocket

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Set up multiple whenState listeners before connecting
    callback1_invoked = false
    callback2_invoked = false
    callback3_invoked = false

    client.connection.when_state(:connected) do |_change|
      callback1_invoked = true
    end

    client.connection.when_state(:connected) do |_change|
      callback2_invoked = true
    end

    client.connection.when_state(:connecting) do |_change|
      callback3_invoked = true
    end

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTED state
    await_state(client.connection, :connected, timeout: 5)

    # NOTE: WAIT(50), a real delay: processing pending events is enough.
    process_pending_events

    # All whenState callbacks were invoked
    expect(callback1_invoked).to be(true)
    expect(callback2_invoked).to be(true)
    expect(callback3_invoked).to be(true)
    close_client(client)
  end

  # UTS: realtime/unit/RTN26a/no-fire-for-past-state-2
  it 'RTN26a - whenState with already-passed state' do
    mock_ws = connected_mock_websocket

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTED state
    await_state(client.connection, :connected, timeout: 5)

    # Now call whenState for a past state (CONNECTING)
    callback_invoked = false

    client.connection.when_state(:connecting) do |_change|
      callback_invoked = true
    end

    # Wait to see if callback is invoked
    # NOTE: WAIT(200), a real delay: processing pending events is enough to show the
    # listener wasn't called.
    process_pending_events

    # Callback should NOT be invoked (we're not in CONNECTING state anymore)
    expect(callback_invoked).to be(false)

    # This demonstrates whenState checks current state, not historical states
    close_client(client)
  end

  # UTS: realtime/unit/RTN26/whenstate-different-states-0
  it 'RTN26 - whenState with different states' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        # Connection attempt fails
        conn.respond_with_refused
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Set up whenState listeners for various states
    initialized_fired = false
    connecting_fired = false
    disconnected_fired = false

    client.connection.when_state(:initialized) do |_change|
      initialized_fired = true
    end

    client.connection.when_state(:connecting) do |_change|
      connecting_fired = true
    end

    client.connection.when_state(:disconnected) do |_change|
      disconnected_fired = true
    end

    # Initially in INITIALIZED
    # NOTE: WAIT(50), a real delay: processing pending events is enough.
    process_pending_events

    # Should fire immediately for current state
    expect(initialized_fired).to be(true)
    expect(connecting_fired).to be(false)
    expect(disconnected_fired).to be(false)

    # Start connection
    in_background { client.connect }

    # Wait for DISCONNECTED (connection will fail)
    # NOTE: the specification gives no fallbackHosts and no mock HTTP client, so the
    # client makes a real connectivity check (RTN17j) and tries the default fallback
    # hosts, all refused, before DISCONNECTED.
    await_state(client.connection, :disconnected, timeout: 5)

    # NOTE: WAIT(50), a real delay: processing pending events is enough.
    process_pending_events

    # All states were reached and callbacks invoked
    expect(initialized_fired).to be(true)
    expect(connecting_fired).to be(true)
    expect(disconnected_fired).to be(true)
    close_client(client)
  end
end
