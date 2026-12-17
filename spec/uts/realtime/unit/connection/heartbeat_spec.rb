# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/heartbeat_test.md in ably/specification.
#
# Spec points: RTN23, RTN23a, RTN23b, RTN23c

require 'uts/uts_helper'

# ably-ruby has both branches, as 2.x does. By default its transport surfaces WebSocket
# ping frames (the transport seam's +on_ping+), so it takes the RTN23b branch: it sends
# heartbeats=false and counts ping frames as activity. With
# +websocket_heartbeats_disabled: true+ it takes the RTN23a branch (heartbeats=true and
# HEARTBEAT messages), so the RTN23a tests pass that option. The RTN23c
# heartbeats=bounce test is for browser builds. The PING and PONG tests apply to every
# client.
RSpec.describe 'UTS realtime/unit/connection/heartbeat' do
  # The CONNECTED ProtocolMessage these tests send. +suffix+ numbers the connection
  # attempt in tests that count them (+"-1"+, +"-2"+), and is empty in those that don't.
  def connected_for(suffix, max_idle_interval:)
    {
      action: :connected,
      connection_id: "connection-id#{suffix}",
      connection_key: "connection-key#{suffix}",
      connection_details: {
        connection_key: "connection-key#{suffix}",
        max_idle_interval: max_idle_interval,
        connection_state_ttl: 120_000
      }
    }
  end

  def client_close_events(mock_ws)
    mock_ws.events.select { |e| e.type == :client_close }
  end

  # RTN23a Tests (HEARTBEAT Protocol Messages)

  # UTS: realtime/unit/RTN23a/heartbeats-true-query-param-0
  it 'RTN23a - Client sends heartbeats=true when ping frames not observable' do
    captured_url = nil

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        captured_url = conn.url
        conn.respond_with_success(connected_for('', max_idle_interval: 15_000))
      end
    )

    client = realtime_client(mock_ws, websocket_heartbeats_disabled: true, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Client should request heartbeats if it cannot observe ping frames
    expect(captured_url.query_params['heartbeats']).to eq('true')
    close_client(client)
  end

  # UTS: realtime/unit/RTN23a/idle-timeout-reconnect-1
  it 'RTN23a - Disconnect and reconnect after maxIdleInterval + realtimeRequestTimeout' do
    connection_attempt_count = 0
    state_changes = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success(connected_for("-#{connection_attempt_count}", max_idle_interval: 5000))
        # Server sends CONNECTED but then no further messages
      end
    )

    client = realtime_client(
      mock_ws,
      # RTN23a: ably-ruby takes this branch when websocket heartbeats are disabled (2.x option).
      websocket_heartbeats_disabled: true,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 2,
      disconnected_retry_timeout: 0.5,
      auto_connect: false
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << change.current
    end

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(connection_attempt_count).to eq(1)

    # Advance time past maxIdleInterval + realtimeRequestTimeout
    # = 5000 + 2000 = 7000ms
    advance_time(7100)

    # After idle timeout fires, the client enters DISCONNECTED and waits
    # disconnectedRetryTimeout before reconnecting. If using fake timers,
    # ensure time is advanced past both the idle timeout AND the retry delay.

    # Wait for the reconnection to complete
    await_state(client.connection, :connected)

    # Verify the full state change sequence
    expect(state_changes).to contain_in_order(:connecting, :connected, :disconnected, :connecting, :connected)

    # Verify two connection attempts were made (initial + reconnect)
    expect(connection_attempt_count).to eq(2)

    # Verify we're connected with new connection details
    expect(client.connection.id).to eq('connection-id-2')

    # Verify the client closed the first WebSocket connection
    expect(client_close_events(mock_ws).length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN23a/heartbeat-resets-timer-2
  it 'RTN23a - HEARTBEAT message resets idle timer' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success(connected_for("-#{connection_attempt_count}", max_idle_interval: 3000))
      end
    )

    client = realtime_client(
      mock_ws,
      # RTN23a: ably-ruby takes this branch when websocket heartbeats are disabled (2.x option).
      websocket_heartbeats_disabled: true,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 1,
      disconnected_retry_timeout: 0.5,
      auto_connect: false
    )

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(connection_attempt_count).to eq(1)

    # Advance time (not enough to trigger timeout: 3000 + 1000 = 4000ms)
    advance_time(2000)
    # Send HEARTBEAT from server - resets timer
    mock_ws.active_connection.send_to_client(action: :heartbeat)
    # Advance time again (2000ms since HEARTBEAT, still within threshold)
    advance_time(2000)
    # Connection should still be alive - no reconnection triggered
    expect(client.connection.state).to eq(:connected)
    expect(connection_attempt_count).to eq(1)

    # Advance time past the timeout window (4100ms since last HEARTBEAT)
    advance_time(2100)

    # After idle timeout fires, the client enters DISCONNECTED and waits
    # disconnectedRetryTimeout before reconnecting. If using fake timers,
    # ensure time is advanced past both the idle timeout AND the retry delay.

    # Wait for reconnection to complete
    await_state(client.connection, :connected)

    # Verify reconnection happened
    expect(connection_attempt_count).to eq(2)

    # Verify the client closed the first WebSocket connection
    expect(client_close_events(mock_ws).length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN23a/any-message-resets-timer-3
  it 'RTN23a - Any protocol message resets idle timer' do
    channel_name = "test-RTN23a-message-#{random_id}"
    connection_attempt_count = 0
    state_changes = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success(connected_for("-#{connection_attempt_count}", max_idle_interval: 2000))
      end
    )

    client = realtime_client(
      mock_ws,
      # RTN23a: ably-ruby takes this branch when websocket heartbeats are disabled (2.x option).
      websocket_heartbeats_disabled: true,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 1,
      disconnected_retry_timeout: 0.5,
      auto_connect: false
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << change.current
    end

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Advance time (timeout is 2000+1000=3000ms)
    advance_time(1500)
    # Send ACK message from server - resets timer
    mock_ws.active_connection.send_to_client(action: :ack, msg_serial: 0)
    # Advance time again (1500ms since ACK, still within threshold)
    advance_time(1500)
    # Connection should still be alive (timer was reset)
    expect(client.connection.state).to eq(:connected)

    # Send MESSAGE from server - resets timer again
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'event', data: 'data' }]
    )
    # Advance time again (1500ms since MESSAGE)
    advance_time(1500)
    # Still only one connection attempt - no timeout yet
    expect(connection_attempt_count).to eq(1)

    # Advance time past timeout without any message (3100ms since last activity)
    advance_time(3100)

    # After idle timeout fires, the client enters DISCONNECTED and waits
    # disconnectedRetryTimeout before reconnecting. If using fake timers,
    # ensure time is advanced past both the idle timeout AND the retry delay.

    # Wait for reconnection to complete
    await_state(client.connection, :connected)

    # Verify the state change sequence includes disconnected
    expect(state_changes).to contain_in_order(:connecting, :connected, :disconnected, :connecting, :connected)

    # Verify two connection attempts were made
    expect(connection_attempt_count).to eq(2)

    # Verify the client closed the first WebSocket connection
    expect(client_close_events(mock_ws).length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN23a/timeout-triggers-reconnect-4
  it 'RTN23a - Heartbeat timeout triggers immediate reconnection' do
    connection_attempt_count = 0
    state_changes = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success(connected_for("-#{connection_attempt_count}", max_idle_interval: 2000))
      end
    )

    client = realtime_client(
      mock_ws,
      # RTN23a: ably-ruby takes this branch when websocket heartbeats are disabled (2.x option).
      websocket_heartbeats_disabled: true,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 1,
      disconnected_retry_timeout: 0.5,
      auto_connect: false
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << change.current
    end

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(connection_attempt_count).to eq(1)

    # Advance time past maxIdleInterval + realtimeRequestTimeout
    # = 2000 + 1000 = 3000ms
    advance_time(3100)

    # After idle timeout fires, the client enters DISCONNECTED and waits
    # disconnectedRetryTimeout before reconnecting. If using fake timers,
    # ensure time is advanced past both the idle timeout AND the retry delay.

    # Wait for reconnection to complete (immediate per RTN15a)
    await_state(client.connection, :connected)

    # Verify the state change sequence shows disconnect then reconnect
    expect(state_changes).to contain_in_order(:connecting, :connected, :disconnected, :connecting, :connected)

    # Verify two connection attempts were made (initial + reconnect)
    expect(connection_attempt_count).to eq(2)

    # Verify the client is now connected with new connection details
    expect(client.connection.state).to eq(:connected)
    expect(client.connection.id).to eq('connection-id-2')

    # Verify the first connection was closed by the client
    expect(client_close_events(mock_ws).length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN23a/reconnect-uses-resume-5
  it 'RTN23a - Reconnection after heartbeat timeout uses resume' do
    connection_attempts = []
    state_changes = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempts << { url: conn.url, attempt_number: connection_attempts.length + 1 }
        conn.respond_with_success(connected_for("-#{connection_attempts.length}", max_idle_interval: 2000))
      end
    )

    client = realtime_client(
      mock_ws,
      # RTN23a: ably-ruby takes this branch when websocket heartbeats are disabled (2.x option).
      websocket_heartbeats_disabled: true,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 1,
      disconnected_retry_timeout: 0.5,
      auto_connect: false
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << change.current
    end

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Advance time past timeout to trigger disconnection and reconnection
    advance_time(3100)

    # After idle timeout fires, the client enters DISCONNECTED and waits
    # disconnectedRetryTimeout before reconnecting. If using fake timers,
    # ensure time is advanced past both the idle timeout AND the retry delay.

    # Wait for reconnection to complete
    await_state(client.connection, :connected)

    # Verify the state change sequence
    expect(state_changes).to contain_in_order(:connecting, :connected, :disconnected, :connecting, :connected)

    expect(connection_attempts.length).to eq(2)

    # First connection should not have resume parameter
    first_url = connection_attempts[0][:url]
    expect(first_url.query_params).not_to have_key('resume')

    # Second connection should include resume parameter with first connectionKey
    second_url = connection_attempts[1][:url]
    expect(second_url.query_params['resume']).to eq('connection-key-1')
    close_client(client)
  end

  # RTN23b Tests (WebSocket Ping Frames)

  # UTS: realtime/unit/RTN23b/heartbeats-false-query-param-0
  it 'RTN23b - Client sends heartbeats=false when ping frames observable' do
    captured_url = nil

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        captured_url = conn.url
        conn.respond_with_success(connected_for('', max_idle_interval: 15_000))
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Client should NOT request heartbeats if it can observe ping frames
    params = captured_url.query_params
    expect(params['heartbeats'] == 'false' || !params.key?('heartbeats')).to be(true)
    close_client(client)
  end

  # UTS: realtime/unit/RTN23b/idle-timeout-reconnect-1
  it 'RTN23b - Disconnect and reconnect after maxIdleInterval + realtimeRequestTimeout (no ping frames)' do
    connection_attempt_count = 0
    state_changes = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success(connected_for("-#{connection_attempt_count}", max_idle_interval: 5000))
        # Server sends CONNECTED but then no further messages or ping frames
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 2,
      disconnected_retry_timeout: 0.5,
      auto_connect: false
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << change.current
    end

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(connection_attempt_count).to eq(1)

    # Advance time past maxIdleInterval + realtimeRequestTimeout
    # = 5000 + 2000 = 7000ms
    advance_time(7100)

    # After idle timeout fires, the client enters DISCONNECTED and waits
    # disconnectedRetryTimeout before reconnecting. If using fake timers,
    # ensure time is advanced past both the idle timeout AND the retry delay.
    # NOTE: the steps advance only 100ms past the idle timeout, less than
    # disconnectedRetryTimeout, so they rely on RTN15a's immediate reconnect rather
    # than the retry delay this comment describes.

    # Wait for the reconnection to complete
    await_state(client.connection, :connected)

    # Verify the full state change sequence
    expect(state_changes).to contain_in_order(:connecting, :connected, :disconnected, :connecting, :connected)

    # Verify two connection attempts were made (initial + reconnect)
    expect(connection_attempt_count).to eq(2)

    # Verify we're connected with new connection details
    expect(client.connection.id).to eq('connection-id-2')

    # Verify the client closed the first WebSocket connection
    expect(client_close_events(mock_ws).length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN23b/ping-frame-resets-timer-2
  it 'RTN23b - Ping frame resets idle timer' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success(connected_for("-#{connection_attempt_count}", max_idle_interval: 3000))
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 1,
      disconnected_retry_timeout: 0.5,
      auto_connect: false
    )

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(connection_attempt_count).to eq(1)

    # Advance time (not enough to trigger timeout: 3000 + 1000 = 4000ms)
    advance_time(2000)
    # Server sends ping frame - resets timer
    mock_ws.active_connection.send_ping_frame
    # Advance time again (2000ms since ping, still within threshold)
    advance_time(2000)
    # Connection should still be alive - no reconnection triggered
    expect(client.connection.state).to eq(:connected)
    expect(connection_attempt_count).to eq(1)

    # Advance time past the timeout window (4100ms since last ping)
    advance_time(2100)

    # After idle timeout fires, the client enters DISCONNECTED and waits
    # disconnectedRetryTimeout before reconnecting. If using fake timers,
    # ensure time is advanced past both the idle timeout AND the retry delay.

    # Wait for reconnection to complete
    await_state(client.connection, :connected)

    # Verify reconnection happened
    expect(connection_attempt_count).to eq(2)

    # Verify the client closed the first WebSocket connection
    expect(client_close_events(mock_ws).length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN23b/any-message-resets-timer-3
  it 'RTN23b - Any protocol message also resets idle timer' do
    channel_name = "test-RTN23b-message-#{random_id}"
    connection_attempt_count = 0
    state_changes = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success(connected_for("-#{connection_attempt_count}", max_idle_interval: 2000))
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 1,
      disconnected_retry_timeout: 0.5,
      auto_connect: false
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << change.current
    end

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Advance time
    advance_time(1500)
    # Send ping frame - resets timer
    mock_ws.active_connection.send_ping_frame
    # Advance time
    advance_time(1500)
    # Still connected
    expect(client.connection.state).to eq(:connected)

    # Send MESSAGE from server - also resets timer
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'event', data: 'data' }]
    )
    # Advance time
    advance_time(1500)
    # Still connected
    expect(client.connection.state).to eq(:connected)

    # Send another ping frame
    mock_ws.active_connection.send_ping_frame
    # Advance time
    advance_time(1500)
    # Still only one connection attempt
    expect(connection_attempt_count).to eq(1)

    # Advance time past timeout without any activity
    advance_time(1600)

    # After idle timeout fires, the client enters DISCONNECTED and waits
    # disconnectedRetryTimeout before reconnecting. If using fake timers,
    # ensure time is advanced past both the idle timeout AND the retry delay.

    # Wait for reconnection to complete
    await_state(client.connection, :connected)

    # Verify the state change sequence includes disconnected
    expect(state_changes).to contain_in_order(:connecting, :connected, :disconnected, :connecting, :connected)

    # Verify two connection attempts
    expect(connection_attempt_count).to eq(2)

    # Verify the client closed the first WebSocket connection
    expect(client_close_events(mock_ws).length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN23b/timeout-triggers-reconnect-4
  it 'RTN23b - Ping frame timeout triggers immediate reconnection' do
    connection_attempt_count = 0
    state_changes = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success(connected_for("-#{connection_attempt_count}", max_idle_interval: 2000))
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 1,
      disconnected_retry_timeout: 0.5,
      auto_connect: false
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << change.current
    end

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(connection_attempt_count).to eq(1)

    # Advance time past maxIdleInterval + realtimeRequestTimeout
    # = 2000 + 1000 = 3000ms
    advance_time(3100)

    # After idle timeout fires, the client enters DISCONNECTED and waits
    # disconnectedRetryTimeout before reconnecting. If using fake timers,
    # ensure time is advanced past both the idle timeout AND the retry delay.

    # Wait for reconnection to complete (immediate per RTN15a)
    await_state(client.connection, :connected)

    # Verify the state change sequence shows disconnect then reconnect
    expect(state_changes).to contain_in_order(:connecting, :connected, :disconnected, :connecting, :connected)

    # Verify two connection attempts were made (initial + reconnect)
    expect(connection_attempt_count).to eq(2)

    # Verify the client is now connected with new connection details
    expect(client.connection.state).to eq(:connected)
    expect(client.connection.id).to eq('connection-id-2')

    # Verify the first connection was closed by the client
    expect(client_close_events(mock_ws).length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN23b/reconnect-uses-resume-5
  it 'RTN23b - Reconnection after ping frame timeout uses resume' do
    connection_attempts = []
    state_changes = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempts << { url: conn.url, attempt_number: connection_attempts.length + 1 }
        conn.respond_with_success(connected_for("-#{connection_attempts.length}", max_idle_interval: 2000))
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 1,
      disconnected_retry_timeout: 0.5,
      auto_connect: false
    )

    # Record all state changes
    client.connection.on do |change|
      state_changes << change.current
    end

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Advance time past timeout to trigger disconnection and reconnection
    advance_time(3100)

    # After idle timeout fires, the client enters DISCONNECTED and waits
    # disconnectedRetryTimeout before reconnecting. If using fake timers,
    # ensure time is advanced past both the idle timeout AND the retry delay.

    # Wait for reconnection to complete
    await_state(client.connection, :connected)

    # Verify the state change sequence
    expect(state_changes).to contain_in_order(:connecting, :connected, :disconnected, :connecting, :connected)

    expect(connection_attempts.length).to eq(2)

    # First connection should not have resume parameter
    first_url = connection_attempts[0][:url]
    expect(first_url.query_params).not_to have_key('resume')

    # Second connection should include resume parameter with first connectionKey
    second_url = connection_attempts[1][:url]
    expect(second_url.query_params['resume']).to eq('connection-key-1')
    close_client(client)
  end

  # UTS: realtime/unit/RTN23b/multiple-pings-keep-alive-6
  it 'RTN23b - Multiple ping frames keep connection alive' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_for('', max_idle_interval: 2000))
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', realtime_request_timeout: 1, auto_connect: false)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Simulate regular ping frames every 1.5 seconds for 10 seconds
    (1..7).each do |_i|
      advance_time(1500)
      mock_ws.active_connection.send_ping_frame
      expect(client.connection.state).to eq(:connected)
    end

    # Connection stayed alive through all ping frames
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end

  # RTN23c Tests (heartbeats=bounce and PING/PONG)

  # UTS: realtime/unit/RTN23c/heartbeats-bounce-query-param-0
  it 'RTN23c - Client sends heartbeats=bounce when its code may be suspended independently of the transport',
     not_applicable: 'heartbeats=bounce is for browser builds, whose code can be suspended while the transport ' \
                     'stays alive; ably-ruby is a server library' do
    captured_url = nil

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        captured_url = conn.url
        conn.respond_with_success(connected_for('', max_idle_interval: 15_000))
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(captured_url.query_params['heartbeats']).to eq('bounce')
    close_client(client)
  end

  # UTS: realtime/unit/RTN23c1/ping-pong-echo-id-0
  it 'RTN23c1 - Client responds to PING with PONG echoing id' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_for('', max_idle_interval: 15_000))
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # PING with an id
    mock_ws.active_connection.send_to_client(action: :ping, id: 'ping-1')
    pong_with_id = mock_ws.await_next_message_from_client

    # PING without an id
    mock_ws.active_connection.send_to_client(action: :ping)
    pong_without_id = mock_ws.await_next_message_from_client

    expect(pong_with_id.action).to eq(:pong)
    expect(pong_with_id.id).to eq('ping-1')
    expect(pong_with_id.msg_serial).to be_nil

    expect(pong_without_id.action).to eq(:pong)
    expect(pong_without_id.id).to be_nil
    expect(pong_without_id.msg_serial).to be_nil

    # A PONG is a bare liveness response; nothing else should be populated
    [pong_with_id, pong_without_id].each do |pong|
      expect(pong.channel).to be_nil
      expect(pong.messages).to be_nil
      expect(pong.presence).to be_nil
    end

    # The client sent nothing else in response to the PINGs (e.g. no HEARTBEAT)
    client_messages = mock_ws.events.select { |e| e.type == :message_from_client }
    expect(client_messages.length).to eq(2)
    close_client(client)
  end

  # UTS: realtime/unit/RTN23c1/pong-regardless-of-heartbeats-param-1
  it 'RTN23c1 - Client responds to PING regardless of heartbeats param' do
    captured_url = nil

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        captured_url = conn.url
        conn.respond_with_success(connected_for('', max_idle_interval: 15_000))
      end
    )

    # NOTE: the specification overrides the platform's default heartbeats value so the
    # test exercises another one. heartbeats=false is ably-ruby's own default (RTN23b),
    # so here the override changes nothing; the test still holds.
    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      transport_params: { 'heartbeats' => 'false' },
      auto_connect: false
    )

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(captured_url.query_params['heartbeats']).to eq('false')

    mock_ws.active_connection.send_to_client(action: :ping, id: 'ping-1')
    pong = mock_ws.await_next_message_from_client

    expect(pong.action).to eq(:pong)
    expect(pong.id).to eq('ping-1')
    close_client(client)
  end

  # UTS: realtime/unit/RTN23a/ping-resets-timer-6
  it 'RTN23a - PING message resets idle timer' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success(connected_for("-#{connection_attempt_count}", max_idle_interval: 3000))
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      realtime_request_timeout: 1,
      disconnected_retry_timeout: 0.5,
      auto_connect: false
    )

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(connection_attempt_count).to eq(1)

    # Advance time (not enough to trigger timeout: 3000 + 1000 = 4000ms)
    advance_time(2000)
    # Send PING from server - resets timer
    mock_ws.active_connection.send_to_client(action: :ping, id: 'ping-1')
    # Advance time again (2000ms since PING, still within threshold)
    advance_time(2000)
    # Connection should still be alive - no reconnection triggered
    expect(client.connection.state).to eq(:connected)
    expect(connection_attempt_count).to eq(1)

    # Advance time past the timeout window (4100ms since last PING)
    advance_time(2100)

    # After idle timeout fires, the client enters DISCONNECTED and waits
    # disconnectedRetryTimeout before reconnecting. If using fake timers,
    # ensure time is advanced past both the idle timeout AND the retry delay.

    # Wait for reconnection to complete
    await_state(client.connection, :connected)

    # Verify reconnection happened
    expect(connection_attempt_count).to eq(2)

    # Verify the client closed the first WebSocket connection
    expect(client_close_events(mock_ws).length).to eq(1)
    close_client(client)
  end
end
