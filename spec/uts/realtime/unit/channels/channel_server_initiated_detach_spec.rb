# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_server_initiated_detach.md in ably/specification.
#
# Spec points: RTL13, RTL13a, RTL13b, RTL13c
#
# Listeners run on the client's dispatch thread. Each test lets the callbacks for an
# attach run (process_pending_events) before it starts recording, and before it reads
# what a listener recorded.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_server_initiated_detach' do
  # UTS: realtime/unit/RTL13a/attached-reattach-triggered-0
  it 'RTL13a - Server DETACHED on ATTACHED channel triggers immediate reattach' do
    channel_name = "test-RTL13a-attached-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          mock_ws.send_to_client(action: :attached, channel: msg.channel)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)
    expect(attach_count).to eq(1)
    process_pending_events

    # Record channel state changes from this point
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Server sends unsolicited DETACHED with error
    mock_ws.active_connection.send_to_client(
      action: :detached,
      channel: channel_name,
      error: { code: 90_198, status_code: 500, message: 'Server detached channel' }
    )

    # Channel should reattach automatically
    await_state(channel, :attached)

    # Two ATTACH messages total: initial + reattach
    expect(attach_count).to eq(2)

    # State change sequence: ATTACHING (with error) -> ATTACHED
    expect(channel_state_changes.length).to be >= 2
    expect(channel_state_changes[0].current).to eq(:attaching)
    expect(channel_state_changes[0].previous).to eq(:attached)
    expect(channel_state_changes[0].reason).not_to be_nil
    expect(channel_state_changes[0].reason.code).to eq(90_198)
    expect(channel_state_changes[1].current).to eq(:attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL13a/suspended-reattach-triggered-1
  it 'RTL13a - Server DETACHED on SUSPENDED channel triggers immediate reattach' do
    channel_name = "test-RTL13a-suspended-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          if attach_count == 1
            # First attach succeeds
            mock_ws.send_to_client(action: :attached, channel: msg.channel)
          elsif attach_count == 2
            # Second attach (after timeout) - don't respond, causing timeout -> SUSPENDED
          else
            # Third attach (after server DETACHED) - succeed
            mock_ws.send_to_client(action: :attached, channel: msg.channel)
          end
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      realtime_request_timeout: 0.1,
      channel_retry_timeout: 60
    )
    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)

    # Force channel into SUSPENDED state by triggering a reattach that times out:
    # Send server-initiated DETACHED to trigger RTL13a reattach
    mock_ws.active_connection.send_to_client(
      action: :detached,
      channel: channel_name,
      error: { code: 90_198, status_code: 500, message: 'Detach 1' }
    )
    await_state(channel, :attaching)

    # Let the reattach timeout -> SUSPENDED
    advance_time(150)
    await_state(channel, :suspended)

    # Now send another server-initiated DETACHED while SUSPENDED
    mock_ws.active_connection.send_to_client(
      action: :detached,
      channel: channel_name,
      error: { code: 90_199, status_code: 500, message: 'Detach 2' }
    )

    # Channel should immediately attempt to reattach and succeed
    await_state(channel, :attached)

    expect(channel.state).to eq(:attached)
    # 3 total ATTACH messages: initial + RTL13a reattach + RTL13a reattach from SUSPENDED
    expect(attach_count).to eq(3)
    close_client(client)
  end

  # UTS: realtime/unit/RTL13b/failed-reattach-suspended-retry-0
  it 'RTL13b - Failed reattach transitions to SUSPENDED with automatic retry' do
    channel_name = "test-RTL13b-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          if attach_count == 1
            # First attach succeeds
            mock_ws.send_to_client(action: :attached, channel: msg.channel)
          elsif attach_count == 2
            # Reattach after server DETACHED - don't respond (timeout)
          elsif attach_count == 3
            # Automatic retry after channelRetryTimeout - succeed
            mock_ws.send_to_client(action: :attached, channel: msg.channel)
          end
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      realtime_request_timeout: 0.1,
      channel_retry_timeout: 0.2
    )
    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)
    process_pending_events

    # Record state changes
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Server sends unsolicited DETACHED
    mock_ws.active_connection.send_to_client(
      action: :detached,
      channel: channel_name,
      error: { code: 90_198, status_code: 500, message: 'Server detached' }
    )

    # Channel should be in ATTACHING (RTL13a)
    await_state(channel, :attaching)
    expect(attach_count).to eq(2)

    # Let reattach timeout -> SUSPENDED (RTL13b)
    advance_time(150)
    await_state(channel, :suspended)

    # Wait for channelRetryTimeout to trigger automatic retry and succeed
    advance_time(250)
    await_state(channel, :attached)
    expect(attach_count).to eq(3)

    expect(channel.state).to eq(:attached)
    expect(attach_count).to eq(3)

    # Verify state sequence: ATTACHING -> SUSPENDED -> ATTACHING -> ATTACHED
    expect(channel_state_changes.map(&:current)).to contain_in_order(:attaching, :suspended, :attaching, :attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL13b/attaching-detached-to-suspended-1
  it 'RTL13b - Server DETACHED while already ATTACHING transitions directly to SUSPENDED' do
    channel_name = "test-RTL13b-attaching-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          if attach_count == 1
            # First attach - don't respond immediately, leave channel in ATTACHING
          elsif attach_count == 2
            # Automatic retry from SUSPENDED - succeed
            mock_ws.send_to_client(action: :attached, channel: msg.channel)
          end
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      realtime_request_timeout: 0.5,
      channel_retry_timeout: 0.2
    )
    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach but don't await it (mock won't respond)
    in_background { channel.attach }
    await_state(channel, :attaching)

    # Record state changes
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Server sends DETACHED while channel is still ATTACHING
    mock_ws.active_connection.send_to_client(
      action: :detached,
      channel: channel_name,
      error: { code: 90_198, status_code: 500, message: 'Server detached' }
    )

    # Channel should go directly to SUSPENDED (RTL13b), not try another reattach
    await_state(channel, :suspended)
    expect(attach_count).to eq(1) # Only the original attach, no second attempt

    # Wait for channelRetryTimeout — automatic retry should succeed
    advance_time(250)
    await_state(channel, :attached)
    expect(attach_count).to eq(2)

    expect(channel.state).to eq(:attached)

    # Verify direct transition to SUSPENDED (no intermediate ATTACHING)
    expect(channel_state_changes[0].current).to eq(:suspended)
    expect(channel_state_changes[0].previous).to eq(:attaching)
    expect(channel_state_changes[0].reason).not_to be_nil
    expect(channel_state_changes[0].reason.code).to eq(90_198)
    close_client(client)
  end

  # UTS: realtime/unit/RTL13b/repeated-failure-cycle-2
  it 'RTL13b - Repeated failures cycle SUSPENDED -> ATTACHING indefinitely' do
    channel_name = "test-RTL13b-repeat-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          if attach_count == 1
            # First attach succeeds
            mock_ws.send_to_client(action: :attached, channel: msg.channel)
          elsif attach_count <= 3
            # Reattach attempts 2 and 3 - don't respond (timeout)
          else
            # Fourth attempt succeeds
            mock_ws.send_to_client(action: :attached, channel: msg.channel)
          end
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      realtime_request_timeout: 0.1,
      channel_retry_timeout: 0.2
    )
    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(attach_count).to eq(1)
    process_pending_events

    # Record state changes
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Server sends DETACHED
    mock_ws.active_connection.send_to_client(
      action: :detached,
      channel: channel_name,
      error: { code: 90_198, status_code: 500, message: 'Detach' }
    )

    await_state(channel, :attaching)
    expect(attach_count).to eq(2)

    # Two cycles of ATTACHING -> timeout -> SUSPENDED -> retry, then the fourth attempt
    # succeeds. Each 50 ms step crosses at most one timer (see above). The cycles take
    # under 700 ms of fake time: 100 + 200 + 100 + 200 x 4/3 at most
    40.times do
      advance_time(50)
      break if channel.state == :attached
    end

    await_state(channel, :attached)
    expect(attach_count).to eq(4)

    expect(channel.state).to eq(:attached)
    expect(attach_count).to eq(4)

    # Verify repeated cycling
    expect(channel_state_changes.map(&:current)).to contain_in_order(
      :attaching, :suspended, :attaching, :suspended, :attaching, :attached
    )
    close_client(client)
  end

  # UTS: realtime/unit/RTL13c/retry-cancelled-disconnected-0
  it 'RTL13c - Retry cancelled when connection is no longer CONNECTED',
     spec_error: 'the mock accepts the immediate reconnect RTN15a requires, so on CONNECTED RTL3d re-attaches ' \
                 'the SUSPENDED channel (a new ATTACH, state ATTACHING), which the test asserts never happens' do
    channel_name = "test-RTL13c-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          # First attach succeeds
          mock_ws.send_to_client(action: :attached, channel: msg.channel) if attach_count == 1
          # Don't respond to reattach attempts (timeout)
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      realtime_request_timeout: 0.1,
      channel_retry_timeout: 0.2
    )
    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(attach_count).to eq(1)

    # Server sends DETACHED
    mock_ws.active_connection.send_to_client(
      action: :detached,
      channel: channel_name,
      error: { code: 90_198, status_code: 500, message: 'Detach' }
    )

    # Reattach triggered (RTL13a) but will timeout
    await_state(channel, :attaching)
    advance_time(150)
    await_state(channel, :suspended)

    # NOTE: the client reconnects at once (RTN15a), so the state it leaves CONNECTED for
    # is transient. The test waits for a recorded change away from CONNECTED instead.
    connection_changes = record_state_changes(client.connection)

    # Now disconnect the connection BEFORE the channelRetryTimeout fires
    mock_ws.active_connection.simulate_disconnect
    await_condition('connection state other than connected') { connection_changes.any? { |c| c.current != :connected } }

    # Record attach_count at this point
    attach_count_after_disconnect = attach_count

    # Advance time well past the channelRetryTimeout
    advance_time(500)

    # No additional ATTACH messages should have been sent after disconnect
    expect(attach_count).to eq(attach_count_after_disconnect)

    # Channel state is now governed by RTL3, not RTL13
    # (connection DISCONNECTED does not affect channel state per RTL3e,
    # so channel should still be SUSPENDED)
    expect(channel.state).to eq(:suspended)
    close_client(client)
  end

  # UTS: realtime/unit/RTL13a/detaching-not-server-initiated-2
  it 'RTL13a - DETACHED while DETACHING is not server-initiated' do
    channel_name = "test-RTL13-detaching-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          mock_ws.send_to_client(action: :attached, channel: msg.channel)
        elsif msg.action == :detach
          mock_ws.send_to_client(action: :detached, channel: msg.channel)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)

    channel.detach

    # Channel should be cleanly DETACHED, not re-attached
    expect(channel.state).to eq(:detached)

    # Only one ATTACH message (the initial attach, no reattach)
    expect(attach_count).to eq(1)
    close_client(client)
  end
end
