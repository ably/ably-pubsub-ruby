# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_detach.md in ably/specification.
#
# Spec points: RTL5, RTL5a, RTL5b, RTL5d, RTL5e, RTL5f, RTL5i, RTL5j, RTL5k, RTL5l
#
# A call the specification starts without awaiting runs in_background. Where the next
# step depends on that call having been made (the test answers it, or advances time
# past its timeout) and the specification has no AWAIT_STATE in between, the test first
# waits for the client to send the call's protocol message (await_sent) or, when the
# call sends none yet, for the call to block (await_blocked).
#
# Listeners run on the client's dispatch thread. Each test lets the callbacks for an
# attach run (process_pending_events) before it starts recording, and before it reads
# what a listener recorded.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_detach' do
  # Waits until the client has sent a protocol message with +action+ for +channel_name+.
  def await_sent(mock_ws, action, channel_name)
    await_condition("#{action} for #{channel_name}") do
      mock_ws.messages_from_client.any? { |m| m.action == action && m.channel == channel_name }
    end
  end

  # UTS: realtime/unit/RTL5a/detach-initialized-noop-0
  it 'RTL5a - Detach when initialized is no-op' do
    channel_name = "test-RTL5a-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    expect(channel.state).to eq(:initialized)

    # Detach from initialized state - should be no-op
    channel.detach

    expect(channel.state).to eq(:initialized).or eq(:detached)
    # No state change events should have been emitted (or only to detached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL5a/detach-already-detached-noop-1
  it 'RTL5a - Detach when already detached is no-op' do
    channel_name = "test-RTL5a-detached-#{random_id}"
    detach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :detach
          detach_message_count += 1
          mock_ws.send_to_client(action: :detached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Attach then detach
    channel.attach
    channel.detach
    expect(channel.state).to eq(:detached)
    expect(detach_message_count).to eq(1)

    # Second detach - should be no-op
    channel.detach

    expect(channel.state).to eq(:detached)
    # NOTE: processing pending events makes sure a DETACH the second call wrongly sent
    # would have reached the mock before the count is read.
    process_pending_events
    expect(detach_message_count).to eq(1) # No additional DETACH message sent
    close_client(client)
  end

  # UTS: realtime/unit/RTL5i/detach-while-detaching-0
  it 'RTL5i - Detach while detaching waits for completion' do
    channel_name = "test-RTL5i-#{random_id}"
    detach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :detach
          detach_message_count += 1
          # Delay response to allow second detach call
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach

    # Start first detach (don't await)
    detach_future1 = in_background { channel.detach }

    # Wait for channel to enter detaching state
    await_state(channel, :detaching)

    # Start second detach while first is pending
    detach_future2 = in_background { channel.detach }
    await_blocked(detach_future2)

    # Now send the DETACHED response
    mock_ws.send_to_client(action: :detached, channel: channel_name)

    # Both should complete
    detach_future1.value
    detach_future2.value

    expect(channel.state).to eq(:detached)
    expect(detach_message_count).to eq(1) # Only one DETACH message sent
    close_client(client)
  end

  # UTS: realtime/unit/RTL5i/detach-while-attaching-1
  it 'RTL5i - Detach while attaching waits then detaches' do
    channel_name = "test-RTL5i-attaching-#{random_id}"
    messages_from_client = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        messages_from_client << msg
        if msg.action == :attach
          # Delay response
          nil
        elsif msg.action == :detach
          mock_ws.send_to_client(action: :detached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach (don't await)
    attach_future = in_background { channel.attach }
    await_state(channel, :attaching)

    # Start detach while attaching
    detach_future = in_background { channel.detach }
    await_blocked(detach_future)

    # Send ATTACHED response - attach completes
    mock_ws.send_to_client(action: :attached, channel: channel_name)

    # Wait for both operations
    # NOTE: the specification allows the superseded attach either to succeed or to fail,
    # so either outcome is accepted here.
    begin
      attach_future.value
    rescue Ably::Exceptions::BaseAblyException
      nil
    end
    detach_future.value

    expect(channel.state).to eq(:detached)
    # Should have: ATTACH, DETACH
    expect(messages_from_client.length).to eq(2)
    expect(messages_from_client[0].action).to eq(:attach)
    expect(messages_from_client[1].action).to eq(:detach)
    close_client(client)
  end

  # UTS: realtime/unit/RTL5b/detach-failed-errors-0
  it 'RTL5b - Detach from failed state results in error' do
    channel_name = "test-RTL5b-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Fail the attachment
          mock_ws.send_to_client(action: :error, channel: channel_name, error: { code: 40_160, message: 'Not permitted' })
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Attach fails - channel enters failed state
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException)
    expect(channel.state).to eq(:failed)

    # Try to detach from failed state
    error = nil
    expect { channel.detach }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(error).not_to be_nil
    expect(channel.state).to eq(:failed) # State unchanged
    close_client(client)
  end

  # UTS: realtime/unit/RTL5j/detach-suspended-to-detached-0
  it 'RTL5j - Detach from suspended transitions to detached' do
    channel_name = "test-RTL5j-#{random_id}"
    detach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Don't respond - let it timeout to suspended
          nil
        elsif msg.action == :detach
          detach_message_count += 1
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      realtime_request_timeout: 0.1 # Short timeout
    )
    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach
    attach_future = in_background { channel.attach }
    await_sent(mock_ws, :attach, channel_name)

    # Let it timeout to suspended
    advance_time(150)
    expect { attach_future.value }.to raise_error(Ably::Exceptions::BaseAblyException)
    expect(channel.state).to eq(:suspended)

    # Detach from suspended
    channel.detach

    expect(channel.state).to eq(:detached)
    process_pending_events
    expect(detach_message_count).to eq(0) # No DETACH message sent - immediate transition
    close_client(client)
  end

  # UTS: realtime/unit/RTL5l/detach-not-connected-immediate-0
  it 'RTL5l - Detach when connection not connected transitions immediately' do
    channel_name = "test-RTL5l-#{random_id}"
    detach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |_conn|
        # Delay connection
      end,
      on_message_from_client: lambda do |msg|
        detach_message_count += 1 if msg.action == :detach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    # Start connecting but don't complete
    in_background { client.connect }
    await_state(client.connection, :connecting)

    # Put channel into attaching state
    in_background { channel.attach }
    await_state(channel, :attaching)

    # Now detach while connection is still connecting
    channel.detach

    expect(channel.state).to eq(:detached)
    expect(detach_message_count).to eq(0) # No DETACH message sent
    close_client(client)
  end

  # UTS: realtime/unit/RTL5l/detach-attached-when-disconnected-1
  it 'RTL5l - Detach ATTACHED channel when connection disconnected',
     spec_error: 'the mock accepts the immediate reconnect RTN15a requires, so RTL3d re-attaches the channel and ' \
                 'the detach runs on a CONNECTED connection and sends DETACH, which the test asserts it does not' do
    # NOTE: the specification's handler sets mock_ws.active_connection = conn and calls
    # conn.respond_with_connected(), neither of which mock_websocket.md defines. Read as
    # respond_with_success(CONNECTED_MESSAGE); the mock tracks the active connection.
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    channel = client.channels.get('test-channel')

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Attach the channel
    mock_ws.on_message_from_client = lambda do |msg|
      mock_ws.active_connection.send_to_client(action: :attached, channel: msg.channel) if msg.action == :attach
    end
    in_background { channel.attach }
    await_state(channel, :attached)

    # NOTE: the client reconnects at once (RTN15a), so DISCONNECTED is transient and
    # await_state, which processes every pending event first, could miss it. The test
    # waits for a recorded change to DISCONNECTED instead.
    connection_changes = record_state_changes(client.connection)

    # Disconnect the transport
    mock_ws.active_connection.simulate_disconnect
    await_condition('connection DISCONNECTED') { connection_changes.any? { |c| c.current == :disconnected } }

    # Now detach while disconnected
    messages_sent = []
    mock_ws.on_message_from_client = ->(msg) { messages_sent << msg }

    in_background { channel.detach }
    await_state(channel, :detached)

    # Channel transitions directly to DETACHED
    expect(channel.state).to eq(:detached)

    # No DETACH message was sent (transport is unavailable)
    detach_messages = messages_sent.select { |m| m.action == :detach }
    expect(detach_messages.length).to eq(0)
  end

  # UTS: realtime/unit/RTL5d/normal-detach-flow-0
  it 'RTL5d - Normal detach flow' do
    channel_name = "test-RTL5d-#{random_id}"
    captured_detach_message = nil

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :detach
          captured_detach_message = msg
          mock_ws.send_to_client(action: :detached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    process_pending_events

    # NOTE: the listener reads channel.state on the dispatch thread, after the IO thread
    # may already have handled the mock's immediate DETACHED. This passes only if
    # channel.state, read from a listener, is the state that listener's event reports.
    state_during_detach = nil
    channel.on(:detaching) { |_change| state_during_detach = channel.state }

    channel.detach
    process_pending_events

    expect(state_during_detach).to eq(:detaching)
    expect(channel.state).to eq(:detached)
    expect(captured_detach_message).not_to be_nil
    expect(captured_detach_message.action).to eq(:detach)
    expect(captured_detach_message.channel).to eq(channel_name)
    close_client(client)
  end

  # UTS: realtime/unit/RTL5f/timeout-returns-previous-state-0
  it 'RTL5f - Detach timeout returns to previous state' do
    channel_name = "test-RTL5f-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :detach
          # Don't respond - simulate timeout
          nil
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      realtime_request_timeout: 0.1 # Short timeout
    )
    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)

    detach_future = in_background { channel.detach }
    await_sent(mock_ws, :detach, channel_name)

    # Advance time past timeout
    advance_time(150)

    error = nil
    expect { detach_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(channel.state).to eq(:attached) # Returns to previous state
    expect(error).not_to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTL5k/attached-while-detaching-0
  it 'RTL5k - ATTACHED received while detaching sends new DETACH' do
    channel_name = "test-RTL5k-#{random_id}"
    detach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :detach
          detach_message_count += 1
          if detach_message_count == 1
            # First DETACH: server sends ATTACHED instead of DETACHED
            mock_ws.send_to_client(action: :attached, channel: channel_name)
          else
            # Second DETACH: respond correctly
            mock_ws.send_to_client(action: :detached, channel: channel_name)
          end
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach

    # Start detach
    channel.detach

    expect(channel.state).to eq(:detached)
    expect(detach_message_count).to eq(2) # Two DETACH messages sent
    close_client(client)
  end

  # UTS: realtime/unit/RTL5k/attached-while-detached-1
  it 'RTL5k - ATTACHED received while detached sends DETACH' do
    channel_name = "test-RTL5k-detached-#{random_id}"
    detach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :detach
          detach_message_count += 1
          mock_ws.send_to_client(action: :detached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    channel.detach
    expect(channel.state).to eq(:detached)
    expect(detach_message_count).to eq(1)

    # Server unexpectedly sends ATTACHED while detached
    mock_ws.send_to_client(action: :attached, channel: channel_name)

    # Let the client process the inbound message (see process_pending_events in uts/README.md)
    process_pending_events

    expect(detach_message_count).to eq(2) # Client sent another DETACH
    expect(channel.state).to eq(:detached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL5/detach-state-change-events-0
  it 'RTL5 - Detach emits state change events' do
    channel_name = "test-RTL5-events-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :detach
          mock_ws.send_to_client(action: :detached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    state_changes = []
    channel.on { |change| state_changes << change }

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    process_pending_events
    state_changes.clear # Clear attach state changes

    channel.detach
    process_pending_events

    expect(state_changes.length).to be >= 2

    # First event: detaching
    expect(state_changes[0].current).to eq(:detaching)
    expect(state_changes[0].previous).to eq(:attached)
    expect(state_changes[0].event).to eq(:detaching)

    # Second event: detached
    expect(state_changes[1].current).to eq(:detached)
    expect(state_changes[1].previous).to eq(:detaching)
    expect(state_changes[1].event).to eq(:detached)
    close_client(client)
  end
end
