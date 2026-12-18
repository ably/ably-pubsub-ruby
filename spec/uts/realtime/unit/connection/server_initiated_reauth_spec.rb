# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/server_initiated_reauth_test.md in ably/specification.
#
# Spec points: RTN22, RTN22a

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/server_initiated_reauth' do
  # UTS: realtime/unit/RTN22/server-auth-triggers-reauth-0
  it 'RTN22 - Server sends AUTH, client re-authenticates' do
    auth_callback_count = 0
    captured_auth_messages = []

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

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

    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Record state changes during reauth
    state_changes = []
    client.connection.on do |change|
      state_changes << change
    end

    # When client sends AUTH back, record it and respond with CONNECTED (update)
    # NOTE: the specification's mock_ws.on_client_message(handler) is the mock's
    # on_message_from_client handler, reassigned.
    mock_ws.on_message_from_client = lambda do |msg|
      if msg.action == :auth
        captured_auth_messages << msg
        mock_ws.active_connection.send_to_client(
          action: :connected,
          connection_id: 'connection-id',
          connection_key: 'connection-key-2',
          connection_details: {
            connection_key: 'connection-key-2',
            max_idle_interval: 15_000,
            connection_state_ttl: 120_000
          }
        )
      end
    end

    # Server requests re-authentication
    mock_ws.active_connection.send_to_client(action: :auth)

    # Wait for the UPDATE event that signals reauth completion
    await_condition('an UPDATE event') { state_changes.any? { |c| c.event == :update } }

    # authCallback was called twice: once for initial connect, once for reauth
    expect(auth_callback_count).to eq(2)

    # Client sent AUTH message back with new token
    expect(captured_auth_messages.length).to eq(1)
    expect(captured_auth_messages[0].auth).not_to be_nil
    expect(captured_auth_messages[0].auth.access_token).to eq('token-2')

    # Connection stayed CONNECTED throughout (no state transitions, only UPDATE)
    connected_to_other = state_changes.reject { |c| c.current == :connected }
    expect(connected_to_other.length).to eq(0)

    # UPDATE event was emitted (RTN24)
    update_events = state_changes.select { |c| c.event == :update }
    expect(update_events.length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN22/stays-connected-during-reauth-1
  it 'RTN22 - Connection remains CONNECTED during server-initiated reauth' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "reauth-token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'conn-1',
          connection_key: 'key-1',
          connection_details: {
            connection_key: 'key-1',
            max_idle_interval: 15_000,
            connection_state_ttl: 120_000
          }
        )
      end
    )

    # Auto-respond to AUTH with CONNECTED
    # NOTE: the specification's mock_ws.on_client_message(handler), as in the test above.
    mock_ws.on_message_from_client = lambda do |msg|
      if msg.action == :auth
        mock_ws.active_connection.send_to_client(
          action: :connected,
          connection_id: 'conn-1',
          connection_key: 'key-1-updated',
          connection_details: {
            connection_key: 'key-1-updated',
            max_idle_interval: 15_000,
            connection_state_ttl: 120_000
          }
        )
      end
    end

    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    state_changes = []
    client.connection.on do |change|
      state_changes << change
    end

    # Server sends AUTH
    mock_ws.active_connection.send_to_client(action: :auth)

    # Wait for UPDATE event
    await_condition('a connection event') { state_changes.length >= 1 }

    # Connection never left CONNECTED
    expect(client.connection.state).to eq(:connected)

    # Only an UPDATE event, no state change events
    expect(state_changes.length).to eq(1)
    expect(state_changes[0].event).to eq(:update)
    expect(state_changes[0].current).to eq(:connected)
    expect(state_changes[0].previous).to eq(:connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTN22a/forced-disconnect-reauth-failure-0
  it 'RTN22a - Forced disconnect on reauth failure' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "recovery-token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'conn-1',
          connection_key: 'key-1',
          connection_details: {
            connection_key: 'key-1',
            max_idle_interval: 15_000,
            connection_state_ttl: 120_000
          }
        )
      end
    )

    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    state_changes = []
    client.connection.on do |change|
      state_changes << change
    end

    # Server forcibly disconnects with token error (simulating reauth timeout)
    mock_ws.active_connection.send_to_client(
      action: :disconnected,
      error: { message: 'Token expired', code: 40_142, status_code: 401 }
    )

    # Wait for client to transition to DISCONNECTED
    # NOTE: AWAIT_STATE disconnected. With a means to renew the token, RTN15h2 has the
    # client reconnect at once, passing through DISCONNECTED only optionally (RTN15h2i),
    # so the state may pass straight through: the test waits for it in the recorded
    # changes. A client that goes straight to CONNECTING, as RTN15h2 allows, fails this
    # test.
    await_condition('DISCONNECTED') { state_changes.any? { |c| c.current == :disconnected } }

    # Client transitioned to DISCONNECTED with the token error
    disconnected_change = state_changes.find { |c| c.current == :disconnected }
    expect(disconnected_change).not_to be_nil
    expect(disconnected_change.reason.code).to eq(40_142)

    # The client should attempt to reconnect (RTN15h token-error recovery
    # will obtain a new token and reconnect)
    close_client(client)
  end
end
