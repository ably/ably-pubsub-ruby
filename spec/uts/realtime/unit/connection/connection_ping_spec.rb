# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/connection_ping_test.md in ably/specification.
#
# Spec points: RTN13, RTN13a, RTN13b, RTN13c, RTN13d, RTN13e

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/connection_ping' do
  # The specification's +SCHEDULE_AFTER(ms): ...+ inside a mock handler: runs the block
  # once the test's clock has moved on +delay_ms+, so with fake timers on it runs inside
  # the +advance_time+ that passes it.
  def schedule_after(delay_ms, &block)
    uts_clock.schedule(delay_ms, &block)
  end

  def heartbeats_sent(mock_ws)
    mock_ws.events.select { |e| e.type == :message_from_client && e.data.action == :heartbeat }
  end

  # UTS: realtime/unit/RTN13a/ping-heartbeat-roundtrip-0
  it 'RTN13a - Ping sends HEARTBEAT and returns round-trip duration' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :heartbeat
          # Echo back a HEARTBEAT with matching id
          mock_ws.active_connection.send_to_client(action: :heartbeat, id: msg.id)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    duration = client.connection.ping

    # Ping should resolve successfully
    expect(duration).not_to be_nil
    expect(duration).to be >= 0

    # Verify a HEARTBEAT was sent by the client
    expect(heartbeats_sent(mock_ws).length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN13e/heartbeat-random-id-0
  it 'RTN13e - HEARTBEAT includes random id for disambiguation' do
    captured_heartbeat_id = nil

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :heartbeat
          captured_heartbeat_id = msg.id
          # First send a HEARTBEAT with a DIFFERENT id (should be ignored)
          mock_ws.active_connection.send_to_client(action: :heartbeat, id: 'wrong-id')
          # Then send a HEARTBEAT with the matching id (should resolve ping)
          mock_ws.active_connection.send_to_client(action: :heartbeat, id: msg.id)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    duration = client.connection.ping

    # Ping should resolve (matched the correct id)
    expect(duration).not_to be_nil
    expect(duration).to be >= 0

    # The sent HEARTBEAT should have had a non-empty id
    expect(captured_heartbeat_id).not_to be_nil
    expect(captured_heartbeat_id.length).to be > 0
    close_client(client)
  end

  # UTS: realtime/unit/RTN13e/no-id-heartbeat-ignored-1
  it 'RTN13e - HEARTBEAT with no id is ignored as ping response' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :heartbeat
          # Send a HEARTBEAT without an id (like a server-initiated heartbeat)
          mock_ws.active_connection.send_to_client(action: :heartbeat)
          # Then send the correct response
          mock_ws.active_connection.send_to_client(action: :heartbeat, id: msg.id)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    duration = client.connection.ping

    # Ping should resolve (ignored the no-id heartbeat, matched the correct one)
    expect(duration).not_to be_nil
    expect(duration).to be >= 0
    close_client(client)
  end

  # UTS: realtime/unit/RTN13e/concurrent-pings-unique-ids-2
  it 'RTN13e - Multiple concurrent pings each get their own response' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :heartbeat
          # Echo back with matching id
          mock_ws.active_connection.send_to_client(action: :heartbeat, id: msg.id)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start two pings concurrently
    ping1_future = in_background { client.connection.ping }
    ping2_future = in_background { client.connection.ping }

    duration1 = ping1_future.value
    duration2 = ping2_future.value

    # Both pings should resolve
    expect(duration1).not_to be_nil
    expect(duration2).not_to be_nil

    # Verify two separate HEARTBEAT messages were sent
    heartbeats = heartbeats_sent(mock_ws)
    expect(heartbeats.length).to eq(2)

    # The two HEARTBEATs should have different ids
    expect(heartbeats[0].data.id).not_to eq(heartbeats[1].data.id)
    close_client(client)
  end

  # UTS: realtime/unit/RTN13c/ping-timeout-0
  it 'RTN13c - Ping times out if no HEARTBEAT response' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
      end
      # No on_message_from_client handler: the server never responds to HEARTBEAT
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', realtime_request_timeout: 2, auto_connect: false)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    ping_future = in_background { client.connection.ping }
    # NOTE: not in the specification. The ping runs on another thread, so the test waits
    # until it has blocked, which means its HEARTBEAT is queued, before advancing time.
    await_blocked(ping_future)

    # Advance time past realtimeRequestTimeout
    advance_time(2100)

    expect { ping_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
      # The error should indicate a timeout
      expect(error.message).to match(/timeout/i)
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN13b/ping-error-initialized-0
  it 'RTN13b - Ping errors in INITIALIZED state' do
    # NOTE: the specification installs no mock here; the client never connects.
    client = realtime_client(nil, key: 'appId.keyId:keySecret', auto_connect: false)

    expect(client.connection.state).to eq(:initialized)

    expect { client.connection.ping }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN13b/ping-error-suspended-1
  it 'RTN13b - Ping errors in SUSPENDED state' do
    enable_fake_timers

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_refused }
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
    await_state(client.connection, :disconnected)

    # Advance past connectionStateTtl to reach SUSPENDED
    advance_time(121_000)
    await_state(client.connection, :suspended)

    expect { client.connection.ping }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN13b/ping-error-closed-2
  it 'RTN13b - Ping errors in CLOSED state' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # NOTE: the specification's AWAIT client.close(). The mock has no handler to answer
    # CLOSE, so close_client closes and answers CLOSE with CLOSED as a server would,
    # rather than leaving close to wait out realtimeRequestTimeout in real time.
    close_client(client)
    await_state(client.connection, :closed)

    expect { client.connection.ping }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN13b/ping-error-failed-3
  it 'RTN13b - Ping errors in FAILED state' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_error({ action: :error, error: { code: 80_000, status_code: 400, message: 'Fatal error' } })
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :failed)

    expect { client.connection.ping }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN13d/ping-deferred-connecting-0
  it 'RTN13d - Ping deferred from CONNECTING state until CONNECTED' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        # Delay the CONNECTED response so we can call ping while CONNECTING
        schedule_after(100) do
          conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
        end
      end,
      on_message_from_client: lambda do |msg|
        mock_ws.active_connection.send_to_client(action: :heartbeat, id: msg.id) if msg.action == :heartbeat
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    enable_fake_timers

    in_background { client.connect }
    # NOTE: the specification asserts CONNECTING straight after connect(). connect runs
    # on another thread here, so the test waits for the state before asserting it.
    await_state(client.connection, :connecting)
    expect(client.connection.state).to eq(:connecting)

    # Call ping while still CONNECTING
    ping_future = in_background { client.connection.ping }
    # NOTE: not in the specification: wait until the ping has been queued before
    # advancing time, so it is called while CONNECTING.
    await_blocked(ping_future)

    # Advance time so the connection completes
    advance_time(200)
    await_state(client.connection, :connected)

    duration = ping_future.value

    # Ping should resolve after connection was established
    expect(duration).not_to be_nil
    expect(duration).to be >= 0

    # Verify HEARTBEAT was sent (only after CONNECTED)
    expect(heartbeats_sent(mock_ws).length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN13d/ping-deferred-disconnected-1
  it 'RTN13d - Ping deferred from DISCONNECTED state until CONNECTED' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        if connection_attempt_count == 1
          # First attempt: connect successfully
          conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
        else
          # Subsequent attempts: also connect successfully
          conn.respond_with_success(connected_message(connection_id: 'conn-id-2', connection_key: 'conn-key-2'))
        end
      end,
      on_message_from_client: lambda do |msg|
        mock_ws.active_connection.send_to_client(action: :heartbeat, id: msg.id) if msg.action == :heartbeat
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', disconnected_retry_timeout: 0.5, auto_connect: false)
    # NOTE: not in the specification; recorded so the transient DISCONNECTED below can be
    # awaited.
    state_changes = record_state_changes(client.connection)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Force disconnect by closing the transport
    mock_ws.active_connection.close_from_server
    # NOTE: AWAIT_STATE disconnected. RTN15a/RTN15h3 make a client that loses its
    # transport while CONNECTED reconnect at once, not after disconnectedRetryTimeout as
    # this test assumes, so DISCONNECTED may pass straight through; the test waits for it
    # in the recorded changes instead. The ping below may then be called once CONNECTED.
    await_condition('DISCONNECTED') { state_changes.any? { |change| change.current == :disconnected } }

    # Call ping while DISCONNECTED
    ping_future = in_background { client.connection.ping }
    # NOTE: not in the specification: wait until the ping has been queued before
    # advancing time, so it is called while DISCONNECTED.
    await_blocked(ping_future)

    # Advance time past disconnectedRetryTimeout so reconnection happens
    advance_time(600)
    await_state(client.connection, :connected)

    duration = ping_future.value

    # Ping should resolve after reconnection
    expect(duration).not_to be_nil
    expect(duration).to be >= 0

    # Verify HEARTBEAT was sent
    expect(heartbeats_sent(mock_ws).length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN13b/deferred-ping-error-failed-4
  it 'RTN13b - Deferred ping errors if connection transitions to FAILED' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        # Respond with fatal error instead of CONNECTED
        schedule_after(100) do
          conn.respond_with_error({ action: :error, error: { code: 80_000, status_code: 400, message: 'Fatal error' } })
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    enable_fake_timers

    in_background { client.connect }
    # NOTE: connect runs on another thread, so the test waits for CONNECTING before
    # asserting it.
    await_state(client.connection, :connecting)
    expect(client.connection.state).to eq(:connecting)

    # Call ping while CONNECTING
    ping_future = in_background { client.connection.ping }
    # NOTE: not in the specification: wait until the ping has been queued.
    await_blocked(ping_future)

    # Advance time so the error response arrives
    advance_time(200)
    await_state(client.connection, :failed)

    expect { ping_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN13b/deferred-ping-error-suspended-5
  it 'RTN13b - Deferred ping errors if connection transitions to SUSPENDED' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_refused }
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      disconnected_retry_timeout: 1,
      suspended_retry_timeout: 0.1,
      fallback_hosts: []
    )

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :disconnected)

    # Call ping while DISCONNECTED
    ping_future = in_background { client.connection.ping }
    # NOTE: not in the specification: wait until the ping has been queued before
    # advancing time.
    await_blocked(ping_future)

    # Advance past connectionStateTtl to reach SUSPENDED
    advance_time(121_000)
    await_state(client.connection, :suspended)

    expect { ping_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN13c/deferred-ping-timeout-1
  it 'RTN13c - Deferred ping times out after realtimeRequestTimeout from CONNECTED' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        schedule_after(100) do
          conn.respond_with_success(connected_message(connection_id: 'conn-id-1', connection_key: 'conn-key-1'))
        end
      end
      # No on_message_from_client: the server never responds to HEARTBEAT
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', realtime_request_timeout: 2, auto_connect: false)

    enable_fake_timers

    in_background { client.connect }
    # NOTE: connect runs on another thread, so the test waits for CONNECTING before
    # asserting it.
    await_state(client.connection, :connecting)
    expect(client.connection.state).to eq(:connecting)

    # Call ping while CONNECTING
    ping_future = in_background { client.connection.ping }
    # NOTE: not in the specification: wait until the ping has been queued.
    await_blocked(ping_future)

    # Advance time so connection completes
    advance_time(200)
    await_state(client.connection, :connected)

    # Advance time past realtimeRequestTimeout
    advance_time(2100)

    expect { ping_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
      expect(error.message).to match(/timeout/i)
    end
    close_client(client)
  end
end
