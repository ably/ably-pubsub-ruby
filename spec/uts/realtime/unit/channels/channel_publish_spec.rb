# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_publish.md in ably/specification.
#
# Spec points: RTL6, RTL6a, RTL6c, RTL6c1, RTL6c2, RTL6c4, RTL6c5, RTL6i, RTL6i1, RTL6i2, RTL6i3, RTL6j,
# RTN7d, RTN7e, RTN19a, RTN19a2, RTN19b
#
# publish blocks until the message is ACKed or NACKed, or the connection fails. A publish the
# specification doesn't await, or that waits on an ACK the test never sends, runs in
# in_background, and the specification's later AWAIT reads its value.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_publish' do
  # UTS: realtime/unit/RTL6i1/publish-name-and-data-0
  it 'RTL6i1 - Publish single message by name and data' do
    channel_name = "test-RTL6i1-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          captured_messages << msg
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    publisher = in_background { channel.publish('greeting', 'hello') }
    await_blocked(publisher)

    expect(captured_messages.length).to eq(1)
    expect(captured_messages[0].action).to eq(:message)
    expect(captured_messages[0].channel).to eq(channel_name)
    expect(captured_messages[0].messages.length).to eq(1)
    expect(captured_messages[0].messages[0].name).to eq('greeting')
    expect(captured_messages[0].messages[0].data).to eq('hello')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6i2/publish-message-array-0
  it 'RTL6i2 - Publish array of Message objects' do
    channel_name = "test-RTL6i2-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          captured_messages << msg
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    publisher = in_background do
      channel.publish([
        Ably::Models::Message.new(name: 'event1', data: 'data1'),
        Ably::Models::Message.new(name: 'event2', data: 'data2'),
        Ably::Models::Message.new(name: 'event3', data: 'data3')
      ])
    end
    await_blocked(publisher)

    expect(captured_messages.length).to eq(1) # Single ProtocolMessage
    expect(captured_messages[0].messages.length).to eq(3)
    expect(captured_messages[0].messages[0].name).to eq('event1')
    expect(captured_messages[0].messages[1].name).to eq('event2')
    expect(captured_messages[0].messages[2].name).to eq('event3')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6i3/null-fields-json-0
  it 'RTL6i3 - Null fields omitted from JSON wire encoding' do
    channel_name = "test-RTL6i3-json-#{random_id}"
    captured_frames = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end,
      on_text_data_frame: lambda do |text|
        decoded = JSON.parse(text)
        captured_frames << decoded if decoded['action'] == UTS::Wire.action_number(:message)
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, use_binary_protocol: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish with name only (null data)
    publisher = in_background { channel.publish('click', nil) }
    await_blocked(publisher)

    # Publish with data only (null name)
    publisher = in_background { channel.publish(nil, 'payload') }
    await_blocked(publisher)

    # Publish with both null
    publisher = in_background { channel.publish(nil, nil) }
    await_blocked(publisher)

    expect(captured_frames.length).to eq(3)

    # First message: name present, data key absent
    msg0 = captured_frames[0]['messages'][0]
    expect(msg0['name']).to eq('click')
    expect(msg0).not_to have_key('data')

    # Second message: data present, name key absent
    msg1 = captured_frames[1]['messages'][0]
    expect(msg1).not_to have_key('name')
    expect(msg1['data']).to eq('payload')

    # Third message: both keys absent
    msg2 = captured_frames[2]['messages'][0]
    expect(msg2).not_to have_key('name')
    expect(msg2).not_to have_key('data')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6i3/null-fields-msgpack-1
  it 'RTL6i3 - Null fields omitted from msgpack wire encoding' do
    channel_name = "test-RTL6i3-msgpack-#{random_id}"
    captured_frames = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end,
      on_binary_data_frame: lambda do |bytes|
        decoded = MessagePack.unpack(bytes)
        captured_frames << decoded if decoded['action'] == UTS::Wire.action_number(:message)
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, use_binary_protocol: true)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish with name only (null data)
    publisher = in_background { channel.publish('click', nil) }
    await_blocked(publisher)

    # Publish with data only (null name)
    publisher = in_background { channel.publish(nil, 'payload') }
    await_blocked(publisher)

    # Publish with both null
    publisher = in_background { channel.publish(nil, nil) }
    await_blocked(publisher)

    expect(captured_frames.length).to eq(3)

    # First message: name present, data key absent
    msg0 = captured_frames[0]['messages'][0]
    expect(msg0['name']).to eq('click')
    expect(msg0).not_to have_key('data')

    # Second message: data present, name key absent
    msg1 = captured_frames[1]['messages'][0]
    expect(msg1).not_to have_key('name')
    expect(msg1['data']).to eq('payload')

    # Third message: both keys absent
    msg2 = captured_frames[2]['messages'][0]
    expect(msg2).not_to have_key('name')
    expect(msg2).not_to have_key('data')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c1/publish-when-attached-0
  it 'RTL6c1 - Publish immediately when CONNECTED and channel ATTACHED' do
    channel_name = "test-RTL6c1-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          captured_messages << msg
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    expect(client.connection.state).to eq(:connected)
    expect(channel.state).to eq(:attached)

    publisher = in_background { channel.publish('test', 'immediate') }
    await_blocked(publisher)

    # Message should have been sent immediately (synchronously captured by mock)
    expect(captured_messages.length).to eq(1)
    expect(captured_messages[0].messages[0].name).to eq('test')
    expect(captured_messages[0].messages[0].data).to eq('immediate')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c1/publish-when-attaching-1
  it 'RTL6c1 - Publish immediately when CONNECTED and channel ATTACHING' do
    channel_name = "test-RTL6c1-attaching-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        # An ATTACH gets no response: the channel stays ATTACHING
        captured_messages << msg if msg.action == :message
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach but don't complete it — channel stays ATTACHING
    in_background { channel.attach }
    await_state(channel, :attaching)

    publisher = in_background { channel.publish('while-attaching', 'data') }
    await_blocked(publisher)

    # Message should have been sent immediately (ATTACHING is neither SUSPENDED nor FAILED)
    expect(captured_messages.length).to eq(1)
    expect(captured_messages[0].messages[0].name).to eq('while-attaching')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c1/publish-when-initialized-2
  it 'RTL6c1 - Publish immediately when CONNECTED and channel INITIALIZED' do
    channel_name = "test-RTL6c1-init-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          captured_messages << msg
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(channel.state).to eq(:initialized)

    publisher = in_background { channel.publish('before-attach', 'data') }
    await_blocked(publisher)

    # Message should have been sent immediately
    expect(captured_messages.length).to eq(1)
    expect(captured_messages[0].messages[0].name).to eq('before-attach')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c2/queued-when-connecting-0
  it 'RTL6c2 - Publish queued when connection is CONNECTING' do
    channel_name = "test-RTL6c2-connecting-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      # Don't respond yet — leave connection in CONNECTING
      on_connection_attempt: ->(_conn) {},
      on_message_from_client: lambda do |msg|
        captured_messages << msg if msg.action == :message
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connecting)

    # Publish while CONNECTING — should be queued
    publisher = in_background { channel.publish('queued', 'waiting') }
    await_blocked(publisher)

    # Message should NOT have been sent yet
    expect(captured_messages.length).to eq(0)

    # Complete the connection
    pending_conn = mock_ws.await_connection_attempt
    pending_conn.respond_with_success(connected_message)
    await_state(client.connection, :connected)

    # Queued message should now have been sent
    expect(captured_messages.length).to eq(1)
    expect(captured_messages[0].messages[0].name).to eq('queued')
    expect(captured_messages[0].messages[0].data).to eq('waiting')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c2/queued-when-disconnected-1
  it 'RTL6c2 - Publish queued when connection is DISCONNECTED' do
    skip 'harness: no way to hold the client in DISCONNECTED. The mock accepts the immediate ' \
         'reconnection (RTN15a) on the IO thread, so the publish is made after the client is ' \
         'CONNECTED again, is sent at once, and message_count_before already counts it'

    channel_name = "test-RTL6c2-disconnected-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        captured_messages << msg if msg.action == :message
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # NOTE: the specification starts recording state changes just after the disconnect. Here
    # recording starts just before it, so the listener can't miss the change: DISCONNECTED is
    # transient (RTN15a reconnects at once), and await_state, which processes pending events
    # first, would never see it.
    # Record state changes to verify DISCONNECTED was reached
    state_changes = record_state_changes(client.connection)

    # Simulate disconnect
    mock_ws.active_connection.simulate_disconnect

    await_condition('the connection to reach DISCONNECTED') { state_changes.any? { |c| c.current == :disconnected } }

    # Publish while DISCONNECTED — should be queued
    publisher = in_background { channel.publish('during-disconnect', 'queued') }
    await_blocked(publisher)

    # Message should NOT have been sent yet (no active connection)
    message_count_before = captured_messages.length

    # After reconnection, the queued message should be sent
    await_state(client.connection, :connected)

    expect(captured_messages.length).to be > message_count_before
    # Find the queued message in captured messages
    queued = captured_messages.select { |m| m.messages[0].name == 'during-disconnect' }
    expect(queued.length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c2/queued-when-initialized-2
  it 'RTL6c2 - Publish queued when connection is INITIALIZED' do
    channel_name = "test-RTL6c2-init-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        captured_messages << msg if msg.action == :message
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    expect(client.connection.state).to eq(:initialized)

    # Publish before connecting — should be queued
    publisher = in_background { channel.publish('pre-connect', 'early') }
    await_blocked(publisher)

    # Message should NOT have been sent
    expect(captured_messages.length).to eq(0)

    # Now connect
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Queued message should now have been sent
    expect(captured_messages.length).to eq(1)
    expect(captured_messages[0].messages[0].name).to eq('pre-connect')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c4/fails-conn-suspended-0
  it 'RTL6c4 - Publish fails when connection is SUSPENDED' do
    channel_name = "test-RTL6c4-suspended-#{random_id}"

    enable_fake_timers

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_refused }
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, disconnected_retry_timeout: 1)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }

    # Advance time past the default connectionStateTtl (DF1a: 120 s)
    # until the connection enters SUSPENDED
    15.times do
      advance_time(10_000)
      break if client.connection.state == :suspended
    end

    await_state(client.connection, :suspended)

    # Publish should fail
    expect { channel.publish('fail', 'should-error') }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
      expect(error.code).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c4/fails-conn-closed-1
  it 'RTL6c4 - Publish fails when connection is CLOSED' do
    channel_name = "test-RTL6c4-closed-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # NOTE: the specification's AWAIT client.close(). The mock has no handler to answer the
    # CLOSE, so close_client answers it with CLOSED, as the server would; a bare client.close
    # would wait out the realtime request timeout instead.
    close_client(client)
    expect(client.connection.state).to eq(:closed)

    expect { channel.publish('fail', 'should-error') }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
      expect(error.code).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c4/fails-conn-failed-2
  it 'RTL6c4 - Publish fails when connection is FAILED' do
    channel_name = "test-RTL6c4-failed-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_error(
          { action: :error, error: { code: 80_000, message: 'Fatal error' } },
          then_close: true
        )
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :failed)

    expect { channel.publish('fail', 'should-error') }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
      expect(error.code).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c4/fails-channel-suspended-3
  it 'RTL6c4 - Publish fails when channel is SUSPENDED' do
    channel_name = "test-RTL6c4-ch-suspended-#{random_id}"
    captured_messages = []

    enable_fake_timers

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        # An ATTACH gets no response: it times out and the channel enters SUSPENDED
        captured_messages << msg if msg.action == :message
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, realtime_request_timeout: 0.1)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach — will timeout and channel enters SUSPENDED
    attach_future = in_background { channel.attach }
    # NOTE: waits for the attach to have been sent, so its timer is running before time moves.
    await_blocked(attach_future)
    advance_time(150)
    expect { attach_future.value }.to raise_error(Ably::Exceptions::BaseAblyException)

    await_state(channel, :suspended)

    # Publish should fail because channel is SUSPENDED
    expect { channel.publish('fail', 'should-error') }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
    end

    expect(captured_messages.length).to eq(0) # No MESSAGE sent to server
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c4/fails-channel-failed-4
  it 'RTL6c4 - Publish fails when channel is FAILED' do
    channel_name = "test-RTL6c4-ch-failed-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :error,
            channel: channel_name,
            error: { code: 40_160, status_code: 401, message: 'Not permitted' }
          )
        elsif msg.action == :message
          captured_messages << msg
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Attach fails → channel enters FAILED
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException)
    expect(channel.state).to eq(:failed)

    # Publish should fail because channel is FAILED
    expect { channel.publish('fail', 'should-error') }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
    end

    expect(captured_messages.length).to eq(0) # No MESSAGE sent to server
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c2/fails-no-queue-messages-3
  it 'RTL6c2 - Publish fails when queueMessages is false and connection not CONNECTED' do
    channel_name = "test-RTL6c2-noqueue-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      # Don't respond — leave connection in CONNECTING
      on_connection_attempt: ->(_conn) {}
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, queue_messages: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connecting)

    expect { channel.publish('fail', 'should-error') }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
      expect(error.code).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c5/no-implicit-attach-0
  it 'RTL6c5 - Publish does not trigger implicit attach' do
    channel_name = "test-RTL6c5-#{random_id}"
    attach_message_count = 0
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_message_count += 1
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          captured_messages << msg
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(channel.state).to eq(:initialized)

    publisher = in_background { channel.publish('no-attach', 'test') }
    await_blocked(publisher)

    # Publish should have been sent (RTL6c1 — CONNECTED, channel not SUSPENDED/FAILED)
    expect(captured_messages.length).to eq(1)

    # Channel should remain INITIALIZED — no implicit attach
    expect(channel.state).to eq(:initialized)
    expect(attach_message_count).to eq(0)
    close_client(client)
  end

  # UTS: realtime/unit/RTL6c2/queued-messages-order-4
  it 'RTL6c2 - Multiple queued messages sent in order after connection' do
    channel_name = "test-RTL6c2-order-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      # Don't respond yet — leave in CONNECTING
      on_connection_attempt: ->(_conn) {},
      on_message_from_client: lambda do |msg|
        captured_messages << msg if msg.action == :message
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connecting)

    # Queue multiple messages
    # NOTE: each publish blocks until ACKed, so each runs on its own thread; waiting for each
    # to block before starting the next keeps them in the specification's order.
    first = in_background { channel.publish('first', '1') }
    await_blocked(first)
    second = in_background { channel.publish('second', '2') }
    await_blocked(second)
    third = in_background { channel.publish('third', '3') }
    await_blocked(third)

    expect(captured_messages.length).to eq(0)

    # Complete the connection
    pending_conn = mock_ws.await_connection_attempt
    pending_conn.respond_with_success(connected_message)
    await_state(client.connection, :connected)

    # All messages should have been sent in order
    expect(captured_messages.length).to eq(3)
    expect(captured_messages[0].messages[0].name).to eq('first')
    expect(captured_messages[1].messages[0].name).to eq('second')
    expect(captured_messages[2].messages[0].name).to eq('third')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6i1/publish-message-object-1
  it 'RTL6i1 - Publish Message object' do
    channel_name = "test-RTL6i1-obj-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          captured_messages << msg
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      use_binary_protocol: false # pins JSON: the assertions read the wire encoding (RSL4d3)
    )
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    publisher = in_background { channel.publish(Ably::Models::Message.new(name: 'custom', data: { 'key' => 'value' })) }
    await_blocked(publisher)

    expect(captured_messages.length).to eq(1)
    expect(captured_messages[0].messages.length).to eq(1)
    expect(captured_messages[0].messages[0].name).to eq('custom')
    # RSL4d3 (via RTL6a): a JSON payload goes on the wire stringified, with encoding "json"
    expect(captured_messages[0].messages[0].data).to be_a(String)
    expect(JSON.parse(captured_messages[0].messages[0].data)).to eq('key' => 'value')
    expect(captured_messages[0].messages[0].encoding).to eq('json')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6j/publish-result-serials-0
  it 'RTL6j - Publish returns PublishResult with serials from ACK' do
    channel_name = "test-RTL6j-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          captured_messages << msg
          # Respond with ACK containing PublishResult with serials
          mock_ws.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: [{ serials: ['abc123'] }]
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    result = channel.publish('greeting', 'hello')

    # Publish should have been sent with msgSerial
    expect(captured_messages.length).to eq(1)
    expect(captured_messages[0].msg_serial).to eq(0)

    # Result should be a PublishResult with serials from the ACK
    expect(result).to be_a(Ably::Models::PublishResult)
    expect(result.serials.length).to eq(1)
    expect(result.serials[0]).to eq('abc123')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6j/batch-publish-serials-1
  it 'RTL6j - Publish returns PublishResult with multiple serials for batch publish' do
    channel_name = "test-RTL6j-batch-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          captured_messages << msg
          # Respond with ACK containing serials for each message
          mock_ws.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: [{ serials: ['serial-1', nil, 'serial-3'] }]
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    result = channel.publish([
      Ably::Models::Message.new(name: 'event1', data: 'data1'),
      Ably::Models::Message.new(name: 'event2', data: 'data2'),
      Ably::Models::Message.new(name: 'event3', data: 'data3')
    ])

    # Single ProtocolMessage with 3 messages
    expect(captured_messages.length).to eq(1)
    expect(captured_messages[0].messages.length).to eq(3)

    # Result should contain serials 1:1 with published messages
    expect(result).to be_a(Ably::Models::PublishResult)
    expect(result.serials.length).to eq(3)
    expect(result.serials[0]).to eq('serial-1')
    expect(result.serials[1]).to be_nil # Conflated message
    expect(result.serials[2]).to eq('serial-3')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6j/incrementing-msg-serial-2
  it 'RTL6j - Sequential publishes get incrementing msgSerial' do
    channel_name = "test-RTL6j-serial-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          captured_messages << msg
          # Respond with ACK, using msgSerial to generate distinct serials
          mock_ws.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: [{ serials: ["serial-#{msg.msg_serial}"] }]
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    result1 = channel.publish('first', '1')
    result2 = channel.publish('second', '2')
    result3 = channel.publish('third', '3')

    # Each outgoing MESSAGE should have incrementing msgSerial
    expect(captured_messages.length).to eq(3)
    expect(captured_messages[0].msg_serial).to eq(0)
    expect(captured_messages[1].msg_serial).to eq(1)
    expect(captured_messages[2].msg_serial).to eq(2)

    # Each publish should resolve with the correct PublishResult
    expect(result1.serials[0]).to eq('serial-0')
    expect(result2.serials[0]).to eq('serial-1')
    expect(result3.serials[0]).to eq('serial-2')
    close_client(client)
  end

  # UTS: realtime/unit/RTL6j/nack-results-error-3
  it 'RTL6j - Publish NACK results in error' do
    channel_name = "test-RTL6j-nack-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          # Respond with NACK
          mock_ws.send_to_client(
            action: :nack,
            msg_serial: msg.msg_serial,
            count: 1,
            error: { code: 40_160, status_code: 401, message: 'Publish rejected' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    expect { channel.publish('rejected', 'data') }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
      expect(error.code).to eq(40_160)
      expect(error.message).to eq('Publish rejected')
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN7e/pending-fail-suspended-0
  it 'RTN7e - Pending publishes fail when connection enters SUSPENDED' do
    channel_name = "test-RTN7e-suspended-#{random_id}"

    enable_fake_timers

    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        if connection_attempt_count == 1
          conn.respond_with_success(
            action: :connected,
            connection_id: 'connection-id',
            connection_details: {
              connection_key: 'connection-key',
              max_idle_interval: 15_000,
              connection_state_ttl: 5000
            }
          )
        else
          # Refuse all reconnection attempts so the connection enters SUSPENDED
          conn.respond_with_refused
        end
      end,
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
        # A MESSAGE gets no ACK: it stays pending
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, disconnected_retry_timeout: 1)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish but don't ACK — message stays pending
    publish_future = in_background { channel.publish('pending', 'data') }
    await_blocked(publish_future)

    # Drop the transport; the mock refuses every reconnection attempt
    mock_ws.active_connection.simulate_disconnect

    # Advance time until connection enters SUSPENDED
    15.times do
      advance_time(2000)
      break if client.connection.state == :suspended
    end

    await_state(client.connection, :suspended)

    # The pending publish should now fail
    expect { publish_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
      expect(error.code).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN7e/pending-fail-closed-1
  it 'RTN7e - Pending publishes fail when connection enters CLOSED' do
    channel_name = "test-RTN7e-closed-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
        # A MESSAGE gets no ACK: it stays pending
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish but don't ACK — message stays pending
    publish_future = in_background { channel.publish('pending', 'data') }
    await_blocked(publish_future)

    # Close the connection
    # NOTE: the specification's AWAIT client.close(). The mock's handler doesn't answer the
    # CLOSE, so close_client answers it with CLOSED, as the server would; a bare client.close
    # would wait out the realtime request timeout instead.
    close_client(client)
    expect(client.connection.state).to eq(:closed)

    # The pending publish should now fail
    expect { publish_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
      expect(error.code).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN7e/pending-fail-failed-2
  it 'RTN7e - Pending publishes fail when connection enters FAILED' do
    channel_name = "test-RTN7e-failed-#{random_id}"
    connection_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        if connection_count == 1
          conn.respond_with_success(connected_message)
        else
          # Fatal error on reconnection attempt
          conn.respond_with_success
        end
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          # Do NOT send ACK — leave message pending
          # Send a fatal error to force FAILED state
          mock_ws.active_connection.send_to_client_and_close(
            action: :error,
            error: { code: 80_000, message: 'Fatal error' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish — server responds with fatal ERROR instead of ACK
    publish_future = in_background { channel.publish('pending', 'data') }

    await_state(client.connection, :failed)

    # The pending publish should now fail
    expect { publish_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
      expect(error.code).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN7e/multiple-pending-fail-3
  it 'RTN7e - Multiple pending publishes all fail on state change' do
    channel_name = "test-RTN7e-multi-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
        # A MESSAGE gets no ACK: they all stay pending
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish multiple messages, none will be ACK'd
    future1 = in_background { channel.publish('msg1', 'data1') }
    await_blocked(future1)
    future2 = in_background { channel.publish('msg2', 'data2') }
    await_blocked(future2)
    future3 = in_background { channel.publish('msg3', 'data3') }
    await_blocked(future3)

    # Close the connection
    # NOTE: the specification's AWAIT client.close(). The mock's handler doesn't answer the
    # CLOSE, so close_client answers it with CLOSED, as the server would.
    close_client(client)

    # All pending publishes should fail
    expect { future1.value }.to raise_error(Ably::Exceptions::BaseAblyException) { |error1| expect(error1).not_to be_nil }
    expect { future2.value }.to raise_error(Ably::Exceptions::BaseAblyException) { |error2| expect(error2).not_to be_nil }
    expect { future3.value }.to raise_error(Ably::Exceptions::BaseAblyException) { |error3| expect(error3).not_to be_nil }
    close_client(client)
  end

  # UTS: realtime/unit/RTN7e/error-represents-reason-4
  it 'RTN7e - Error passed to publish callback represents the reason for the state change' do
    channel_name = "test-RTN7e-error-reason-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          # Do NOT send ACK — leave message pending
          # Send a fatal error to force FAILED state with a specific reason
          mock_ws.active_connection.send_to_client_and_close(
            action: :error,
            error: { code: 80_019, status_code: 400, message: 'Connection closed due to admin action' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish — server responds with fatal ERROR instead of ACK
    publish_future = in_background { channel.publish('pending', 'data') }

    await_state(client.connection, :failed)

    # The pending publish should fail with the same error that caused the state change
    expect { publish_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      # The error should represent the reason for the state change
      expect(error).not_to be_nil
      expect(error.code).to eq(80_019)
      expect(error.status).to eq(400)
      expect(error.message).to eq('Connection closed due to admin action')
    end

    # Verify the connection's errorReason matches
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80_019)
    close_client(client)
  end

  # UTS: realtime/unit/RTN7d/fail-disconnected-no-queue-0
  it 'RTN7d - Pending publishes fail on DISCONNECTED when queueMessages is false' do
    channel_name = "test-RTN7d-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
        # A MESSAGE gets no ACK: it stays pending
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, queue_messages: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish but don't ACK — message stays pending
    publish_future = in_background { channel.publish('pending', 'data') }
    await_blocked(publish_future)

    # NOTE: the specification starts recording state changes just after the disconnect. Here
    # recording starts just before it, so the listener can't miss the change: DISCONNECTED is
    # transient (the mock accepts the RTN15a reconnection at once), and await_state, which
    # processes pending events first, would never see it.
    # Record state changes to verify DISCONNECTED was reached
    state_changes = record_state_changes(client.connection)

    # Disconnect — triggers DISCONNECTED state
    mock_ws.active_connection.simulate_disconnect

    await_condition('the connection to reach DISCONNECTED') { state_changes.any? { |c| c.current == :disconnected } }

    # The pending publish should fail immediately on DISCONNECTED
    expect { publish_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) do |error|
      expect(error).not_to be_nil
      expect(error.code).not_to be_nil
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTN7d/survive-disconnected-queue-1
  it 'RTN7d - Pending publishes survive DISCONNECTED when queueMessages is true (default)' do
    channel_name = "test-RTN7d-default-#{random_id}"
    captured_messages = []

    enable_fake_timers

    connection_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          captured_messages << msg
          if connection_count >= 2
            # ACK on reconnection
            mock_ws.send_to_client(
              action: :ack,
              msg_serial: msg.msg_serial,
              count: 1,
              res: [{ serials: ['serial-ack'] }]
            )
          end
          # First connection: do NOT ACK — leave pending
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish but don't ACK — message stays pending
    publish_future = in_background { channel.publish('pending', 'data') }
    await_blocked(publish_future)

    # Disconnect
    mock_ws.active_connection.simulate_disconnect

    # Reconnect
    advance_time(2000)
    await_state(client.connection, :connected)

    # The publish should eventually succeed (resent on new transport, then ACK'd)
    result = publish_future.value

    expect(result).to be_a(Ably::Models::PublishResult)
    expect(result.serials[0]).to eq('serial-ack')
    close_client(client)
  end

  # UTS: realtime/unit/RTN19a/resent-on-new-transport-0
  it 'RTN19a - Pending messages resent on new transport after disconnect' do
    channel_name = "test-RTN19a-#{random_id}"
    captured_messages = []

    enable_fake_timers

    connection_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message
          captured_messages << { msg: msg, connection: connection_count }
          if connection_count >= 2
            # ACK on second connection
            mock_ws.send_to_client(
              action: :ack,
              msg_serial: msg.msg_serial,
              count: 1,
              res: [{ serials: ['serial-resent'] }]
            )
          end
          # First connection: do NOT ACK
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish — will be sent on first transport, no ACK received
    publish_future = in_background { channel.publish('resend-me', 'data') }
    await_blocked(publish_future)

    # Verify message was sent on first transport
    first_transport_messages = captured_messages.select { |m| m[:connection] == 1 && m[:msg].action == :message }
    expect(first_transport_messages.length).to eq(1)

    # Disconnect
    mock_ws.active_connection.simulate_disconnect

    # Reconnect
    advance_time(2000)
    await_state(client.connection, :connected)

    # The publish should succeed (resent and ACK'd on new transport)
    result = publish_future.value

    # Message should have been sent on both transports
    second_transport_messages = captured_messages.select { |m| m[:connection] == 2 && m[:msg].action == :message }
    expect(second_transport_messages.length).to be >= 1

    # The resent message should have the same content
    expect(second_transport_messages[0][:msg].messages[0].name).to eq('resend-me')

    # Publish should have resolved successfully
    expect(result).to be_a(Ably::Models::PublishResult)
    expect(result.serials[0]).to eq('serial-resent')
    close_client(client)
  end

  # UTS: realtime/unit/RTN19a2/same-serial-on-resume-0
  it 'RTN19a2 - Resent messages keep same msgSerial on successful resume' do
    channel_name = "test-RTN19a2-resume-#{random_id}"
    captured_messages = []
    original_connection_id = 'connection-abc'

    enable_fake_timers

    connection_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        # Both connections use the same connectionId = successful resume (RTN15c6)
        conn.respond_with_success(
          action: :connected,
          connection_id: original_connection_id,
          connection_key: "key-#{connection_count}"
        )
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message && msg.messages[0].name == 'acked'
          # The two warm-up publishes are ACK'd at once on the first transport
          mock_ws.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: [{ serials: ['serial-acked'] }]
          )
        elsif msg.action == :message
          captured_messages << { msg: msg, connection: connection_count }
          if connection_count >= 2
            mock_ws.send_to_client(
              action: :ack,
              msg_serial: msg.msg_serial,
              count: 1,
              res: [{ serials: ['serial-resumed'] }]
            )
          end
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish two messages and let them be ACK'd, so they take msgSerials 0 and 1. The
    # messages under test then carry 2 and 3, which differ from the 0 and 1 that a counter
    # reset (RTN15c7) would give them on resend
    channel.publish('acked', 'data-a')
    channel.publish('acked', 'data-b')

    # Publish two more messages — neither will be ACK'd on the first transport
    future1 = in_background { channel.publish('msg1', 'data1') }
    await_blocked(future1)
    future2 = in_background { channel.publish('msg2', 'data2') }
    await_blocked(future2)

    # Capture original msgSerials
    first_transport_msgs = captured_messages.select { |m| m[:connection] == 1 && m[:msg].action == :message }
    original_serial1 = first_transport_msgs[0][:msg].msg_serial
    original_serial2 = first_transport_msgs[1][:msg].msg_serial
    expect(original_serial1).to eq(2)
    expect(original_serial2).to eq(3)

    # Disconnect and reconnect (successful resume — same connectionId)
    mock_ws.active_connection.simulate_disconnect
    advance_time(2000)
    await_state(client.connection, :connected)

    future1.value
    future2.value

    # Messages resent on second transport should have the SAME msgSerials
    second_transport_msgs = captured_messages.select { |m| m[:connection] == 2 && m[:msg].action == :message }
    expect(second_transport_msgs.length).to eq(2)
    expect(second_transport_msgs[0][:msg].msg_serial).to eq(original_serial1)
    expect(second_transport_msgs[1][:msg].msg_serial).to eq(original_serial2)
    close_client(client)
  end

  # UTS: realtime/unit/RTN19a2/new-serial-failed-resume-1
  it 'RTN19a2 - Resent messages get new msgSerial on failed resume' do
    channel_name = "test-RTN19a2-failed-resume-#{random_id}"
    captured_messages = []

    enable_fake_timers

    connection_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        if connection_count == 1
          conn.respond_with_success(
            action: :connected,
            connection_id: 'connection-first',
            connection_key: 'key-first'
          )
        else
          # Failed resume — different connectionId + error (RTN15c7)
          conn.respond_with_success(
            action: :connected,
            connection_id: 'connection-new',
            connection_key: 'key-new',
            error: { code: 80_018, message: 'Connection not resumable' }
          )
        end
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :message && msg.messages[0].name == 'acked'
          # The two warm-up publishes are ACK'd at once on the first transport
          mock_ws.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: [{ serials: ['serial-acked'] }]
          )
        elsif msg.action == :message
          captured_messages << { msg: msg, connection: connection_count }
          if connection_count >= 2
            mock_ws.send_to_client(
              action: :ack,
              msg_serial: msg.msg_serial,
              count: 1,
              res: [{ serials: ['serial-new'] }]
            )
          end
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Publish two messages and let them be ACK'd, so they take msgSerials 0 and 1. The
    # messages under test then carry 2 and 3, which differ from the 0 and 1 that a counter
    # reset (RTN15c7) would give them on resend
    channel.publish('acked', 'data-a')
    channel.publish('acked', 'data-b')

    # Publish two more messages, with msgSerials 2 and 3 — neither will be ACK'd on the first transport
    future1 = in_background { channel.publish('msg1', 'data1') }
    await_blocked(future1)
    future2 = in_background { channel.publish('msg2', 'data2') }
    await_blocked(future2)

    # Verify original serials
    first_transport_msgs = captured_messages.select { |m| m[:connection] == 1 && m[:msg].action == :message }
    expect(first_transport_msgs[0][:msg].msg_serial).to eq(2)
    expect(first_transport_msgs[1][:msg].msg_serial).to eq(3)

    # Disconnect and reconnect (failed resume — different connectionId + error)
    mock_ws.active_connection.simulate_disconnect
    advance_time(2000)
    await_state(client.connection, :connected)

    future1.value
    future2.value

    # Messages resent on second transport should have NEW msgSerials starting from 0
    # (RTN15c7 resets the internal msgSerial counter), not their original 2 and 3
    second_transport_msgs = captured_messages.select { |m| m[:connection] == 2 && m[:msg].action == :message }
    expect(second_transport_msgs.length).to eq(2)
    expect(second_transport_msgs[0][:msg].msg_serial).to eq(0)
    expect(second_transport_msgs[1][:msg].msg_serial).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTN19b/attach-resent-on-reconnect-0
  it 'RTN19b - Pending ATTACH resent on new transport after disconnect' do
    channel_name = "test-RTN19b-attach-#{random_id}"
    captured_attach_messages = []

    enable_fake_timers

    connection_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          captured_attach_messages << { msg: msg, connection: connection_count }
          if connection_count >= 2
            # Respond with ATTACHED on second connection
            mock_ws.send_to_client(action: :attached, channel: msg.channel)
          end
          # First connection: don't respond — leave channel ATTACHING
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach but don't respond — channel stays ATTACHING
    attach_future = in_background { channel.attach }
    await_state(channel, :attaching)

    # Verify ATTACH was sent on first transport
    first_transport_attaches = captured_attach_messages.select { |m| m[:connection] == 1 }
    expect(first_transport_attaches.length).to eq(1)
    expect(first_transport_attaches[0][:msg].channel).to eq(channel_name)

    # Disconnect and reconnect
    mock_ws.active_connection.simulate_disconnect
    advance_time(2000)
    await_state(client.connection, :connected)

    # Attach should complete (ATTACH resent and responded to on new transport)
    attach_future.value

    expect(channel.state).to eq(:attached)

    # ATTACH should have been resent on second transport
    second_transport_attaches = captured_attach_messages.select { |m| m[:connection] == 2 }
    expect(second_transport_attaches.length).to be >= 1
    expect(second_transport_attaches[0][:msg].channel).to eq(channel_name)
    close_client(client)
  end

  # UTS: realtime/unit/RTN19b/detach-resent-on-reconnect-1
  it 'RTN19b - Pending DETACH resent on new transport after disconnect' do
    channel_name = "test-RTN19b-detach-#{random_id}"
    captured_detach_messages = []

    enable_fake_timers

    connection_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: msg.channel)
        elsif msg.action == :detach
          captured_detach_messages << { msg: msg, connection: connection_count }
          if connection_count >= 2
            # Respond with DETACHED on second connection
            mock_ws.send_to_client(action: :detached, channel: msg.channel)
          end
          # First connection: don't respond — leave channel DETACHING
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Start detach but don't respond — channel stays DETACHING
    detach_future = in_background { channel.detach }
    await_state(channel, :detaching)

    # Verify DETACH was sent on first transport
    first_transport_detaches = captured_detach_messages.select { |m| m[:connection] == 1 }
    expect(first_transport_detaches.length).to eq(1)

    # Disconnect and reconnect
    mock_ws.active_connection.simulate_disconnect
    advance_time(2000)
    await_state(client.connection, :connected)

    # Detach should complete (DETACH resent and responded to on new transport)
    detach_future.value

    expect(channel.state).to eq(:detached)

    # DETACH should have been resent on second transport
    second_transport_detaches = captured_detach_messages.select { |m| m[:connection] == 2 }
    expect(second_transport_detaches.length).to be >= 1
    expect(second_transport_detaches[0][:msg].channel).to eq(channel_name)
    close_client(client)
  end
end
