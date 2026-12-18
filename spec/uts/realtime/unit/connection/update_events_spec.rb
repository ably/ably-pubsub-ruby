# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/update_events_test.md in ably/specification.
#
# Spec points: RTN24

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/update_events' do
  # UTS: realtime/unit/RTN24/connected-emits-update-0
  it 'RTN24 - CONNECTED message while already CONNECTED emits UPDATE event' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'connection-id-1',
          connection_key: 'connection-key-1',
          connection_details: {
            connection_key: 'connection-key-1',
            max_idle_interval: 15_000,
            connection_state_ttl: 120_000,
            client_id: 'client-123'
          }
        )
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Track events
    connected_events = []
    update_events = []

    client.connection.on(:connected) do |change|
      connected_events << change
    end

    client.connection.on(:update) do |change|
      update_events << change
    end

    # Start connection
    in_background { client.connect }

    # Wait for initial CONNECTED state
    await_state(client.connection, :connected, timeout: 5)

    # Verify initial connection
    expect(connected_events.length).to eq(1)
    expect(update_events.length).to eq(0)

    # Server sends another CONNECTED message (e.g., after reauth)
    # Note: connectionId is a top-level ProtocolMessage field, NOT inside
    # connectionDetails, so it never changes for an in-progress connection.
    mock_ws.active_connection.send_to_client(
      action: :connected,
      connection_id: 'connection-id-1',
      connection_details: {
        connection_key: 'connection-key-1',
        max_idle_interval: 20_000, # Different value
        connection_state_ttl: 120_000,
        client_id: 'client-123'
      }
    )

    # Wait for event to be processed
    # NOTE: the specification waits 100ms of real time; processing pending events is
    # enough.
    process_pending_events

    # State remains CONNECTED
    expect(client.connection.state).to eq(:connected)

    # No additional CONNECTED event was emitted
    expect(connected_events.length).to eq(1)

    # UPDATE event was emitted
    expect(update_events.length).to eq(1)

    # UPDATE event has correct structure
    update_change = update_events[0]
    expect(update_change.previous).to eq(:connected)
    expect(update_change.current).to eq(:connected)
    expect(update_change.reason).to be_nil # No error in this case

    # connection.id and connection.key are unchanged — connectionId is a
    # top-level ProtocolMessage field not inside connectionDetails, so RTN24's
    # "connectionDetails must override stored details" does not apply to it.
    expect(client.connection.id).to eq('connection-id-1')
    expect(client.connection.key).to eq('connection-key-1')
    close_client(client)
  end

  # UTS: realtime/unit/RTN24/update-event-with-error-1
  it 'RTN24 - UPDATE event with error reason' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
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
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Track UPDATE events
    update_events = []

    client.connection.on(:update) do |change|
      update_events << change
    end

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTED state
    await_state(client.connection, :connected, timeout: 5)

    # Server sends CONNECTED with error (e.g., token was renewed due to expiry)
    mock_ws.active_connection.send_to_client(
      action: :connected,
      connection_id: 'connection-id-1',
      connection_details: {
        connection_key: 'connection-key-1',
        max_idle_interval: 15_000,
        connection_state_ttl: 120_000
      },
      error: { code: 40_142, status_code: 401, message: 'Token expired; renewed automatically' }
    )

    # Wait for event to be processed
    # NOTE: the specification waits 100ms of real time; processing pending events is
    # enough.
    process_pending_events

    # UPDATE event was emitted
    expect(update_events.length).to eq(1)

    # UPDATE event has error reason
    update_change = update_events[0]
    expect(update_change.previous).to eq(:connected)
    expect(update_change.current).to eq(:connected)
    expect(update_change.reason).not_to be_nil
    expect(update_change.reason.code).to eq(40_142)
    expect(update_change.reason.status_code).to eq(401)
    expect(update_change.reason.message).to include('Token expired')
    close_client(client)
  end

  # UTS: realtime/unit/RTN24/connection-details-override-2
  it 'RTN24 - ConnectionDetails override' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'connection-id-1',
          connection_details: {
            connection_key: 'connection-key-1',
            max_idle_interval: 10_000,
            connection_state_ttl: 60_000,
            max_message_size: 16_384,
            server_id: 'server-1',
            client_id: 'client-original'
          }
        )
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTED state
    await_state(client.connection, :connected, timeout: 5)

    # Verify initial connection
    expect(client.connection.id).to eq('connection-id-1')
    expect(client.connection.key).to eq('connection-key-1')

    # Server sends new CONNECTED with different connectionDetails (RTN24)
    # connectionId stays the same — the server never changes it for an
    # in-progress connection.
    mock_ws.active_connection.send_to_client(
      action: :connected,
      connection_id: 'connection-id-1',
      connection_details: {
        connection_key: 'connection-key-1',
        max_idle_interval: 20_000, # Changed
        connection_state_ttl: 120_000, # Changed
        max_message_size: 32_768, # Changed
        server_id: 'server-2', # Changed
        client_id: 'client-original' # Unchanged: RTN24 overrides operational
        # parameters, not the connection's identity
      }
    )

    # Wait for update to be processed
    # NOTE: the specification waits 100ms of real time; processing pending events is
    # enough.
    process_pending_events

    # connection.id is unchanged (not inside connectionDetails)
    expect(client.connection.id).to eq('connection-id-1')
    expect(client.connection.key).to eq('connection-key-1')

    # connectionDetails fields were overridden (RTN21)
    # The exact accessors for these details may vary by implementation.
    # The effect can be observed indirectly — e.g., the heartbeat timeout
    # changes when maxIdleInterval is overridden.

    # State remains CONNECTED
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTN24/no-duplicate-connected-event-3
  it 'RTN24 - No duplicate CONNECTED event' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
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
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Track all events
    all_events = []

    # Subscribe to all connection events
    %i[initialized connecting connected disconnected suspended closing closed failed].each do |state|
      client.connection.on(state) do |change|
        all_events << { type: 'state', state: state, change: change }
      end
    end

    # Also subscribe to UPDATE
    client.connection.on(:update) do |change|
      all_events << { type: 'update', change: change }
    end

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTED state
    await_state(client.connection, :connected, timeout: 5)

    # Record event count after initial connection
    initial_event_count = all_events.length

    # Send multiple CONNECTED messages (same connectionId — it never changes)
    [1, 2, 3].each do |_i|
      mock_ws.active_connection.send_to_client(
        action: :connected,
        connection_id: 'connection-id-1',
        connection_details: {
          connection_key: 'connection-key-1',
          max_idle_interval: 15_000,
          connection_state_ttl: 120_000
        }
      )
      # NOTE: the specification waits 50ms of real time; processing pending events is
      # enough.
      process_pending_events
    end

    # Exactly 3 UPDATE events were added (one per subsequent CONNECTED message)
    new_events = all_events[initial_event_count..]
    expect(new_events.length).to eq(3)

    # All new events are UPDATE events, not CONNECTED state events
    new_events.each do |event|
      expect(event[:type]).to eq('update')
      expect(event[:change].previous).to eq(:connected)
      expect(event[:change].current).to eq(:connected)
    end

    # No additional CONNECTED state events were emitted
    connected_state_events = all_events.select { |event| event[:type] == 'state' && event[:state] == :connected }
    expect(connected_state_events.length).to eq(1) # Only the initial one
    close_client(client)
  end
end
