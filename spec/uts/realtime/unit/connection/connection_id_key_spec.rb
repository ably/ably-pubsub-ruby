# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/connection_id_key_test.md in ably/specification.
#
# Spec points: RTN8, RTN8a, RTN8b, RTN8c, RTN8d, RTN9, RTN9a, RTN9b, RTN9c, RTN9d

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/connection_id_key' do
  # UTS: realtime/unit/RTN8a/id-unset-until-connected-0
  it 'RTN8a - Connection ID is unset until connected' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message(connection_id: 'unique-conn-id-1', connection_key: 'conn-key-1'))
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Before connecting, id should be null
    expect(client.connection.id).to be_nil

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(client.connection.id).to eq('unique-conn-id-1')
    close_client(client)
  end

  # UTS: realtime/unit/RTN9a/key-unset-until-connected-0
  it 'RTN9a - Connection key is unset until connected' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message(connection_id: 'unique-conn-id-1', connection_key: 'conn-key-1'))
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Before connecting, key should be null
    expect(client.connection.key).to be_nil

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(client.connection.key).to eq('conn-key-1')
    close_client(client)
  end

  # UTS: realtime/unit/RTN8b/id-unique-per-connection-0
  it 'RTN8b - Connection ID is unique per connection' do
    connection_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        conn.respond_with_success(
          connected_message(
            connection_id: "conn-id-#{connection_count}",
            connection_key: "conn-key-#{connection_count}"
          )
        )
      end
    )

    client1 = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    client2 = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client1.connect }
    await_state(client1.connection, :connected)

    in_background { client2.connect }
    await_state(client2.connection, :connected)

    expect(client1.connection.id).not_to eq(client2.connection.id)
    expect(client1.connection.id).to eq('conn-id-1')
    expect(client2.connection.id).to eq('conn-id-2')
    close_client(client1)
    close_client(client2)
  end

  # UTS: realtime/unit/RTN9b/key-unique-per-connection-0
  it 'RTN9b - Connection key is unique per connection' do
    connection_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        conn.respond_with_success(
          connected_message(
            connection_id: "conn-id-#{connection_count}",
            connection_key: "conn-key-#{connection_count}"
          )
        )
      end
    )

    client1 = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    client2 = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client1.connect }
    await_state(client1.connection, :connected)

    in_background { client2.connect }
    await_state(client2.connection, :connected)

    expect(client1.connection.key).not_to eq(client2.connection.key)
    expect(client1.connection.key).to eq('conn-key-1')
    expect(client2.connection.key).to eq('conn-key-2')
    close_client(client1)
    close_client(client2)
  end

  # UTS: realtime/unit/RTN8d/id-null-after-closed-0
  it 'RTN8d - Connection ID is null in terminal/non-connected states' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    expect(client.connection.id).to eq('conn-id-1')

    # Close the connection
    # NOTE: the specification's AWAIT client.close() needs the server to answer the client's
    # CLOSE, which nothing in the specification does; a bare client.close would wait out
    # realtimeRequestTimeout (RTN12b). close_client closes and answers CLOSE with CLOSED.
    close_client(client)
    await_state(client.connection, :closed)

    expect(client.connection.id).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTN9d/key-null-after-closed-0
  it 'RTN9d - Connection key is null in terminal/non-connected states' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    expect(client.connection.key).to eq('conn-key-1')

    # Close the connection
    # NOTE: the specification's AWAIT client.close() needs the server to answer the client's
    # CLOSE, which nothing in the specification does; a bare client.close would wait out
    # realtimeRequestTimeout (RTN12b). close_client closes and answers CLOSE with CLOSED.
    close_client(client)
    await_state(client.connection, :closed)

    expect(client.connection.key).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTN8d/id-key-null-after-failed-1
  it 'RTN8d, RTN9d - ID and key null after FAILED' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_error(
          action: :error,
          error: { code: 80_000, status_code: 400, message: 'Fatal error' }
        )
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :failed)

    expect(client.connection.id).to be_nil
    expect(client.connection.key).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTN8d/id-key-retained-in-suspended-2
  it 'RTN8d, RTN9d - ID and key retained in SUSPENDED' do
    enable_fake_timers

    # Connect successfully on the first attempt, then refuse all reconnection
    # attempts so the connection ends up suspended.
    attempt = 0
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        if attempt.zero?
          conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
        else
          conn.respond_with_refused
        end
        attempt += 1
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      disconnected_retry_timeout: 1,
      suspended_retry_timeout: 0.1,
      fallback_hosts: []
    )

    in_background { client.connect }
    await_state(client.connection, :connected)
    expect(client.connection.id).to eq('conn-id-1')
    expect(client.connection.key).to eq('conn-key-1')

    # Drop the transport; subsequent attempts are refused, moving to DISCONNECTED
    mock_ws.active_connection.simulate_disconnect
    await_state(client.connection, :disconnected)

    # Advance past connectionStateTtl to reach SUSPENDED
    advance_time(121_000)
    await_state(client.connection, :suspended)

    # RTN8d, RTN9d: id and key are retained, not cleared
    expect(client.connection.id).to eq('conn-id-1')
    expect(client.connection.key).to eq('conn-key-1')
    close_client(client)
  end
end
