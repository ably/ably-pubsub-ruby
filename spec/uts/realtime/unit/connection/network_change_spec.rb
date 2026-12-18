# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/network_change_test.md in ably/specification.
#
# Spec points: RTN20, RTN20a, RTN20b, RTN20c

require 'uts/uts_helper'

# RTN20 applies only "when the client library can subscribe to the Operating System events
# for network/internet connectivity changes". ably-ruby is a server library with no OS
# network monitoring, so every test here is gated not_applicable. They are translated as
# if the client took a network listener through a private +:network_listener+ option and
# the harness had a +UTS::MockNetworkListener+; neither exists.
RSpec.describe 'UTS realtime/unit/connection/network_change' do
  no_os_network_events = 'RTN20 is optional, for clients that subscribe to OS network connectivity events; ' \
                         'ably-ruby is a server library with no OS network monitoring'

  # UTS: realtime/unit/RTN20a/network-loss-connected-disconnects-0
  it 'RTN20a - Network loss while CONNECTED triggers immediate DISCONNECTED transition',
     not_applicable: no_os_network_events do
    skip 'harness: no MockNetworkListener, and the client has no network listener seam'

    connection_attempt_count = 0
    state_changes = []

    mock_network = UTS::MockNetworkListener.new

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success(
          action: :connected,
          connection_id: "connection-id-#{connection_attempt_count}",
          connection_key: "connection-key-#{connection_attempt_count}",
          connection_details: {
            connection_key: "connection-key-#{connection_attempt_count}",
            max_idle_interval: 15_000,
            connection_state_ttl: 120_000
          }
        )
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      use_binary_protocol: false,
      network_listener: mock_network
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << { current: change.current, previous: change.previous, reason: change.reason }
    end

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(connection_attempt_count).to eq(1)

    # Simulate OS reporting network loss
    mock_network.simulate_network_lost

    # The client should transition to DISCONNECTED and then automatically
    # attempt to reconnect (per RTN15). Wait for the full cycle to complete.
    # The reconnection may succeed immediately since the mock WebSocket
    # always accepts connections.
    await_state(client.connection, :connected, timeout: 10)

    # Verify the state change sequence includes DISCONNECTED transition
    # NOTE: the specification matches partial records ({ current: ... }); the test
    # compares the current states in order.
    expect(state_changes.map { |s| s[:current] }).to contain_in_order(
      :connecting, :connected, :disconnected, :connecting, :connected
    )

    # Verify the DISCONNECTED state change has an appropriate reason
    disconnected_change = state_changes.find { |s| s[:current] == :disconnected }
    expect(disconnected_change[:reason]).not_to be_nil

    # Verify reconnection happened
    expect(connection_attempt_count).to eq(2)

    close_client(client)
  end

  # UTS: realtime/unit/RTN20a/network-loss-connecting-disconnects-1
  it 'RTN20a - Network loss while CONNECTING triggers DISCONNECTED transition', not_applicable: no_os_network_events do
    skip 'harness: no MockNetworkListener, and the client has no network listener seam'

    connection_attempt_count = 0
    state_changes = []

    mock_network = UTS::MockNetworkListener.new

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        if connection_attempt_count == 1
          # First attempt: don't respond yet - leave in CONNECTING state.
          # The network loss event will fire while we're still connecting.
          # Do NOT call respond_with_success here.
        else
          # Subsequent attempts succeed
          conn.respond_with_success(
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
      auto_connect: false,
      use_binary_protocol: false,
      network_listener: mock_network
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << change.current
    end

    # Start connecting - the mock won't respond, so we stay in CONNECTING
    in_background { client.connect }
    await_state(client.connection, :connecting)

    # Simulate OS reporting network loss while still CONNECTING
    mock_network.simulate_network_lost

    # Client should transition to DISCONNECTED, then eventually reconnect
    await_state(client.connection, :connected, timeout: 10)

    # Verify the state change sequence
    expect(state_changes).to contain_in_order(:connecting, :disconnected, :connecting, :connected)

    # The first connection attempt was abandoned, second succeeded
    expect(connection_attempt_count).to be >= 2

    close_client(client)
  end

  # UTS: realtime/unit/RTN20b/network-available-disconnected-connects-0
  it 'RTN20b - Network available while DISCONNECTED triggers immediate connect attempt',
     not_applicable: no_os_network_events do
    skip 'harness: no MockNetworkListener, and the client has no network listener seam'

    connection_attempt_count = 0
    state_changes = []

    mock_network = UTS::MockNetworkListener.new

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        if connection_attempt_count == 1
          # First connection succeeds
          conn.respond_with_success(
            action: :connected,
            connection_id: 'connection-id-1',
            connection_key: 'connection-key-1',
            connection_details: {
              connection_key: 'connection-key-1',
              max_idle_interval: 15_000,
              connection_state_ttl: 120_000
            }
          )
        elsif connection_attempt_count == 2
          # Second attempt (after disconnect) fails - puts client in DISCONNECTED
          conn.respond_with_refused
        else
          # Third attempt (triggered by network available) succeeds
          conn.respond_with_success(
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

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      disconnected_retry_timeout: 30, # 30 seconds - deliberately long
      auto_connect: false,
      use_binary_protocol: false,
      network_listener: mock_network
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << change.current
    end

    enable_fake_timers

    # Connect successfully
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Force disconnect - the reconnection attempt will fail (respond_with_refused),
    # putting the client into DISCONNECTED state with a 30-second retry timer.
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data
    ws_connection.simulate_disconnect

    # Wait for the client to reach DISCONNECTED after the failed reconnection
    await_state(client.connection, :disconnected, timeout: 5)

    # Record the connection attempt count before network event
    attempts_before = connection_attempt_count

    # Simulate OS reporting network is now available.
    # This should trigger an IMMEDIATE connection attempt, bypassing the
    # 30-second disconnectedRetryTimeout.
    mock_network.simulate_network_available

    # Should connect immediately without needing to advance time
    await_state(client.connection, :connected, timeout: 5)

    # Verify the state change sequence
    expect(state_changes).to contain_in_order(:connecting, :connected, :disconnected, :connecting, :connected)

    # A new connection attempt was made immediately after network available event
    expect(connection_attempt_count).to be > attempts_before

    # Successfully reconnected
    expect(client.connection.state).to eq(:connected)

    close_client(client)
  end

  # UTS: realtime/unit/RTN20c/network-available-connecting-restarts-0
  it 'RTN20c - Network available while CONNECTING restarts the connection attempt',
     not_applicable: no_os_network_events do
    skip 'harness: no MockNetworkListener, and the client has no network listener seam'

    connection_attempt_count = 0
    state_changes = []

    mock_network = UTS::MockNetworkListener.new

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        if connection_attempt_count == 1
          # First attempt: don't respond - leave pending (simulates slow connection)
          # The network-available event will fire while this attempt is pending.
        else
          # Second attempt (restarted after network event) succeeds
          conn.respond_with_success(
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
      auto_connect: false,
      use_binary_protocol: false,
      network_listener: mock_network
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << change.current
    end

    # Start connecting - the mock won't respond to the first attempt,
    # leaving the client in CONNECTING state
    in_background { client.connect }
    await_state(client.connection, :connecting)

    expect(connection_attempt_count).to eq(1)

    # Simulate OS reporting network is now available while still CONNECTING.
    # The client should abandon the pending connection and start a new attempt.
    mock_network.simulate_network_available

    # The restarted connection attempt should succeed
    await_state(client.connection, :connected, timeout: 10)

    # The first connection attempt was abandoned and a new one was made
    expect(connection_attempt_count).to be >= 2

    # Client is now connected
    expect(client.connection.state).to eq(:connected)

    close_client(client)
  end
end
