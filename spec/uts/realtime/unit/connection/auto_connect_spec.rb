# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/auto_connect_test.md in ably/specification.
#
# Spec points: RTN3

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/auto_connect' do
  # UTS: realtime/unit/RTN3/auto-connect-true-0
  it 'RTN3 - autoConnect true initiates connection immediately' do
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

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret')

    await_state(client.connection, :connected, timeout: 5)

    expect(client.connection.state).to eq(:connected)
    expect(client.connection.id).to eq('connection-id')
    close_client(client)
  end

  # UTS: realtime/unit/RTN3/auto-connect-false-1
  it 'RTN3 - autoConnect false does not initiate connection' do
    connection_attempted = false

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempted = true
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

    # NOTE: the specification waits 500ms of real time. A real delay is never needed
    # here: if the constructor had started a connection, the attempt would be queued
    # already, so processing pending events is enough to prove it wasn't.
    process_pending_events

    expect(connection_attempted).to be(false)
    expect(client.connection.state).to eq(:initialized)
    close_client(client)
  end

  # UTS: realtime/unit/RTN3/explicit-connect-after-false-2
  it 'RTN3 - explicit connect after autoConnect false' do
    connection_attempted = false

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempted = true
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

    expect(client.connection.state).to eq(:initialized)
    expect(connection_attempted).to be(false)

    in_background { client.connect }

    await_state(client.connection, :connected, timeout: 5)

    expect(connection_attempted).to be(true)
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end
end
