# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_subscribe.md in ably/specification.
#
# Spec points: RTL7, RTL7a, RTL7b, RTL7g, RTL7h, RTL7f, RTL8, RTL8a, RTL8b, RTL8c, RTL17, RTL22, RTL22a,
# RTL22b, RTL22c, RTL22d, MFI1, MFI2, MFI2a, MFI2b, MFI2c, MFI2d, MFI2e
#
# subscribe blocks until the channel is attached, unless attach_on_subscribe is false (TB4)
# or the channel is attached already. A subscribe whose attach the mock never completes, or
# completes with an error, runs in in_background. Listeners run on the dispatch thread, so
# what they record is read after process_pending_events.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_subscribe' do
  # UTS: realtime/unit/RTL7a/subscribe-all-messages-0
  it 'RTL7a - Subscribe with no name receives all messages' do
    channel_name = "test-RTL7a-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    received_messages = []
    channel.subscribe { |message| received_messages << message }

    # Server sends messages with different names
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'event1', data: 'data1' }]
    )

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'event2', data: 'data2' }]
    )

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: nil, data: 'data3' }]
    )

    process_pending_events

    expect(received_messages.length).to eq(3)
    expect(received_messages[0].name).to eq('event1')
    expect(received_messages[0].data).to eq('data1')
    expect(received_messages[1].name).to eq('event2')
    expect(received_messages[1].data).to eq('data2')
    expect(received_messages[2].name).to be_nil
    expect(received_messages[2].data).to eq('data3')
    close_client(client)
  end

  # UTS: realtime/unit/RTL7a/multiple-messages-per-protocol-1
  it 'RTL7a - Subscribe receives multiple messages from a single ProtocolMessage' do
    channel_name = "test-RTL7a-multi-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    received_messages = []
    channel.subscribe { |message| received_messages << message }

    # Server sends a single ProtocolMessage with multiple messages
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        { name: 'batch1', data: 'first' },
        { name: 'batch2', data: 'second' },
        { name: 'batch3', data: 'third' }
      ]
    )

    process_pending_events

    expect(received_messages.length).to eq(3)
    expect(received_messages[0].name).to eq('batch1')
    expect(received_messages[1].name).to eq('batch2')
    expect(received_messages[2].name).to eq('batch3')
    close_client(client)
  end

  # UTS: realtime/unit/RTL7b/name-filtered-subscribe-0
  it 'RTL7b - Subscribe with name only receives matching messages' do
    channel_name = "test-RTL7b-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    received_messages = []
    channel.subscribe('target') { |message| received_messages << message }

    # Server sends messages with different names
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'other', data: 'should-not-receive' }]
    )

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'target', data: 'should-receive' }]
    )

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: nil, data: 'no-name-should-not-receive' }]
    )

    process_pending_events

    expect(received_messages.length).to eq(1)
    expect(received_messages[0].name).to eq('target')
    expect(received_messages[0].data).to eq('should-receive')
    close_client(client)
  end

  # UTS: realtime/unit/RTL7b/multiple-name-subscriptions-1
  it 'RTL7b - Multiple name-specific subscriptions are independent' do
    channel_name = "test-RTL7b-multi-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    alpha_messages = []
    beta_messages = []

    channel.subscribe('alpha') { |message| alpha_messages << message }

    channel.subscribe('beta') { |message| beta_messages << message }

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        { name: 'alpha', data: 'a1' },
        { name: 'beta', data: 'b1' },
        { name: 'alpha', data: 'a2' },
        { name: 'gamma', data: 'g1' }
      ]
    )

    process_pending_events

    expect(alpha_messages.length).to eq(2)
    expect(alpha_messages[0].data).to eq('a1')
    expect(alpha_messages[1].data).to eq('a2')

    expect(beta_messages.length).to eq(1)
    expect(beta_messages[0].data).to eq('b1')
    close_client(client)
  end

  # UTS: realtime/unit/RTL7g/implicit-attach-initialized-0
  it 'RTL7g - Subscribe triggers implicit attach when attachOnSubscribe is true' do
    channel_name = "test-RTL7g-#{random_id}"
    attach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_message_count += 1
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    # Default attachOnSubscribe is true
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(channel.state).to eq(:initialized)

    received_messages = []
    channel.subscribe { |message| received_messages << message }

    # Wait for implicit attach to complete
    await_state(channel, :attached)

    expect(channel.state).to eq(:attached)
    expect(attach_message_count).to eq(1)

    # Verify the listener was registered by sending a message
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'test', data: 'hello' }]
    )
    process_pending_events
    expect(received_messages.length).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTL7g/implicit-attach-detached-1
  it 'RTL7g - Subscribe triggers implicit attach from DETACHED state' do
    channel_name = "test-RTL7g-detached-#{random_id}"
    attach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_message_count += 1
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :detach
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
    expect(attach_message_count).to eq(1)

    # Subscribe should trigger implicit attach from DETACHED
    channel.subscribe { |_message| }

    await_state(channel, :attached)

    expect(channel.state).to eq(:attached)
    expect(attach_message_count).to eq(2)
    close_client(client)
  end

  # UTS: realtime/unit/RTL7g/listener-registered-attach-fails-2
  it 'RTL7g - Listener registered even if implicit attach fails' do
    channel_name = "test-RTL7g-fail-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Fail the attach with a channel error
          mock_ws.send_to_client(
            action: :error,
            channel: channel_name,
            error: { code: 40_160, status_code: 401, message: 'Not permitted' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    received_messages = []
    # NOTE: subscribe raises once the implicit attach fails, so it runs in the background and
    # its result is never read: the test is about the listener staying registered.
    in_background { channel.subscribe { |message| received_messages << message } }

    # Wait for the channel to enter FAILED from the rejected attach
    await_state(channel, :failed)

    # Verify the listener was registered despite the failed attach.
    # Re-attach the channel so messages can flow.
    # First, reset mock to succeed on attach:
    mock_ws.on_message_from_client = lambda do |msg|
      mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
    end
    channel.attach

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'test', data: 'after-reattach' }]
    )

    process_pending_events

    expect(received_messages.length).to eq(1)
    expect(received_messages[0].data).to eq('after-reattach')
    close_client(client)
  end

  # UTS: realtime/unit/RTL7h/no-attach-on-subscribe-0
  it 'RTL7h - Subscribe does not attach when attachOnSubscribe is false' do
    channel_name = "test-RTL7h-#{random_id}"
    attach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_message_count += 1
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(channel.state).to eq(:initialized)

    channel.subscribe { |_message| }

    # NOTE: processes pending events so that an attach, had subscribe started one, would have
    # been sent by now.
    process_pending_events

    # Channel should remain INITIALIZED — no attach triggered
    expect(channel.state).to eq(:initialized)
    expect(attach_message_count).to eq(0)
    close_client(client)
  end

  # UTS: realtime/unit/RTL7g/no-attach-when-attached-3
  it 'RTL7g - Subscribe does not attach when already attached' do
    channel_name = "test-RTL7g-already-#{random_id}"
    attach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_message_count += 1
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(attach_message_count).to eq(1)

    # Subscribe on already-attached channel — no additional attach
    channel.subscribe { |_message| }

    # NOTE: processes pending events so that a second ATTACH, had subscribe sent one, would
    # have been counted by now.
    process_pending_events

    expect(channel.state).to eq(:attached)
    expect(attach_message_count).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTL7g/no-attach-when-attaching-4
  it 'RTL7g - Subscribe does not attach when already attaching' do
    channel_name = "test-RTL7g-attaching-#{random_id}"
    attach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        # Don't respond yet — leave channel in ATTACHING
        attach_message_count += 1 if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach but don't complete it
    in_background { channel.attach }
    await_state(channel, :attaching)
    expect(attach_message_count).to eq(1)

    # Subscribe while attaching — should not trigger another attach
    # NOTE: subscribe waits for the attach, which never completes, so it runs in the background.
    subscriber = in_background { channel.subscribe { |_message| } }
    await_blocked(subscriber)

    expect(channel.state).to eq(:attaching)
    expect(attach_message_count).to eq(1) # No additional ATTACH message sent
    close_client(client)
  end

  # UTS: realtime/unit/RTL17/no-delivery-when-not-attached-0
  it 'RTL17 - Messages not delivered when channel is not ATTACHED' do
    channel_name = "test-RTL17-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |_msg|
        # An ATTACH gets no response: the channel stays ATTACHING
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    received_messages = []
    channel.subscribe { |message| received_messages << message }

    # Start attach but don't complete it — channel stays ATTACHING
    in_background { channel.attach }
    await_state(channel, :attaching)

    # Server sends a message while channel is still ATTACHING
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'premature', data: 'should-not-deliver' }]
    )

    process_pending_events

    # Message should not have been delivered
    expect(received_messages.length).to eq(0)
    close_client(client)
  end

  # UTS: realtime/unit/RTL7f/no-echo-messages-0
  it 'RTL7f - Messages not echoed when echoMessages is false' do
    # NOTE: the specification lets an SDK that leaves echo suppression to the server
    # (echo=false on the connection URL) adapt this test to assert that parameter instead.
    # The threaded client doesn't exist yet, so this is the client-side filtering form as
    # the specification writes it.
    channel_name = "test-RTL7f-#{random_id}"
    connection_id = 'conn-self-123'

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(
          action: :connected,
          connection_id: connection_id,
          connection_key: 'key-456'
        )
      end,
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, echo_messages: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    received_messages = []
    channel.subscribe { |message| received_messages << message }

    # Server echoes back a message with this connection's connectionId
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      connection_id: connection_id,
      messages: [{ name: 'echo', data: 'from-self' }]
    )

    # Server sends a message from a different connection
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      connection_id: 'conn-other-789',
      messages: [{ name: 'remote', data: 'from-other' }]
    )

    process_pending_events

    # Only the message from the other connection should be delivered
    expect(received_messages.length).to eq(1)
    expect(received_messages[0].name).to eq('remote')
    expect(received_messages[0].data).to eq('from-other')
    close_client(client)
  end

  # UTS: realtime/unit/RTL8a/unsubscribe-specific-listener-0
  it 'RTL8a - Unsubscribe specific listener from all messages' do
    channel_name = "test-RTL8a-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    messages_a = []
    messages_b = []

    listener_a = ->(message) { messages_a << message }
    listener_b = ->(message) { messages_b << message }

    channel.subscribe(&listener_a)
    channel.subscribe(&listener_b)

    # Both listeners receive first message
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'msg1', data: 'first' }]
    )

    process_pending_events

    expect(messages_a.length).to eq(1)
    expect(messages_b.length).to eq(1)

    # Unsubscribe listener_a
    channel.unsubscribe(&listener_a)

    # Only listener_b should receive second message
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'msg2', data: 'second' }]
    )

    process_pending_events

    expect(messages_a.length).to eq(1) # Did not receive second message
    expect(messages_b.length).to eq(2) # Received both messages
    expect(messages_b[1].name).to eq('msg2')
    close_client(client)
  end

  # UTS: realtime/unit/RTL8b/unsubscribe-named-listener-0
  it 'RTL8b - Unsubscribe listener from specific name' do
    channel_name = "test-RTL8b-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    received_messages = []
    listener = ->(message) { received_messages << message }

    # Subscribe to two different names with the same listener
    channel.subscribe('alpha', &listener)
    channel.subscribe('beta', &listener)

    # Both subscriptions active
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        { name: 'alpha', data: 'a1' },
        { name: 'beta', data: 'b1' }
      ]
    )
    process_pending_events
    expect(received_messages.length).to eq(2)

    # Unsubscribe only from "alpha"
    channel.unsubscribe('alpha', &listener)

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        { name: 'alpha', data: 'a2' },
        { name: 'beta', data: 'b2' }
      ]
    )

    process_pending_events

    # "alpha" unsubscribed but "beta" still active
    expect(received_messages.length).to eq(3)
    expect(received_messages[2].name).to eq('beta')
    expect(received_messages[2].data).to eq('b2')
    close_client(client)
  end

  # UTS: realtime/unit/RTL8c/unsubscribe-all-listeners-0
  it 'RTL8c - Unsubscribe with no arguments removes all listeners' do
    channel_name = "test-RTL8c-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    messages_all = []
    messages_named = []

    channel.subscribe { |message| messages_all << message }
    channel.subscribe('specific') { |message| messages_named << message }

    # Both listeners receive
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'specific', data: 'first' }]
    )
    process_pending_events
    expect(messages_all.length).to eq(1)
    expect(messages_named.length).to eq(1)

    # Unsubscribe all
    channel.unsubscribe

    # No listeners should receive
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        { name: 'specific', data: 'second' },
        { name: 'other', data: 'third' }
      ]
    )

    process_pending_events

    expect(messages_all.length).to eq(1) # No new messages
    expect(messages_named.length).to eq(1) # No new messages
    close_client(client)
  end

  # UTS: realtime/unit/RTL8a/unsubscribe-noop-not-subscribed-1
  it 'RTL8a - Unsubscribe listener not currently subscribed is no-op' do
    channel_name = "test-RTL8a-noop-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    received_messages = []
    active_listener = ->(message) { received_messages << message }
    unused_listener = ->(_message) {}

    channel.subscribe(&active_listener)

    # Unsubscribe a listener that was never subscribed — should be no-op
    channel.unsubscribe(&unused_listener)

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'test', data: 'still-works' }]
    )

    process_pending_events

    # Existing subscription should be unaffected
    expect(received_messages.length).to eq(1)
    expect(received_messages[0].data).to eq('still-works')
    close_client(client)
  end

  # UTS: realtime/unit/RTL22a/filter-matching-name-0
  it 'RTL22a - Subscribe with MessageFilter matching name' do
    channel_name = "test-RTL22a-name-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    filtered_messages = []
    filter = Ably::Models::MessageFilter.new(name: 'target-event')
    channel.subscribe(filter) { |message| filtered_messages << message }

    # Server sends messages with different names
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'target-event', data: 'match-1' }]
    )

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'other-event', data: 'no-match' }]
    )

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'target-event', data: 'match-2' }]
    )

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: nil, data: 'no-name' }]
    )

    process_pending_events

    expect(filtered_messages.length).to eq(2)
    expect(filtered_messages[0].name).to eq('target-event')
    expect(filtered_messages[0].data).to eq('match-1')
    expect(filtered_messages[1].name).to eq('target-event')
    expect(filtered_messages[1].data).to eq('match-2')
    close_client(client)
  end

  # UTS: realtime/unit/RTL22a/filter-matching-ref-timeserial-1
  it 'RTL22a - Subscribe with MessageFilter matching extras.ref.timeserial' do
    channel_name = "test-RTL22a-ref-timeserial-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    filtered_messages = []
    filter = Ably::Models::MessageFilter.new(ref_timeserial: 'abc123@1700000000000-0')
    channel.subscribe(filter) { |message| filtered_messages << message }

    # Message with matching extras.ref.timeserial
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        {
          name: 'reply', data: 'match',
          extras: { 'ref' => { 'timeserial' => 'abc123@1700000000000-0', 'type' => 'com.ably.reply' } }
        }
      ]
    )

    # Message with different extras.ref.timeserial
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        {
          name: 'reply', data: 'no-match',
          extras: { 'ref' => { 'timeserial' => 'xyz789@1700000000000-0', 'type' => 'com.ably.reply' } }
        }
      ]
    )

    # Message with no extras.ref at all
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'plain', data: 'no-ref' }]
    )

    # Another message with matching extras.ref.timeserial
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        {
          name: 'reaction', data: 'match-2',
          extras: { 'ref' => { 'timeserial' => 'abc123@1700000000000-0', 'type' => 'com.ably.reaction' } }
        }
      ]
    )

    process_pending_events

    expect(filtered_messages.length).to eq(2)
    expect(filtered_messages[0].data).to eq('match')
    expect(filtered_messages[1].data).to eq('match-2')
    close_client(client)
  end

  # UTS: realtime/unit/RTL22b/filter-isref-false-0
  it 'RTL22b - Subscribe with MessageFilter isRef false delivers only messages without extras.ref' do
    channel_name = "test-RTL22b-isref-false-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    filtered_messages = []
    filter = Ably::Models::MessageFilter.new(is_ref: false)
    channel.subscribe(filter) { |message| filtered_messages << message }

    # Message WITHOUT extras.ref (no extras at all)
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'plain', data: 'no-extras' }]
    )

    # Message WITH extras.ref — should NOT be delivered
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        {
          name: 'reply', data: 'has-ref',
          extras: { 'ref' => { 'timeserial' => 'abc123@1700000000000-0', 'type' => 'com.ably.reply' } }
        }
      ]
    )

    # Message with extras but no ref field — should be delivered
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        {
          name: 'annotated', data: 'extras-no-ref',
          extras: { 'headers' => { 'custom-key' => 'custom-value' } }
        }
      ]
    )

    # Another message WITH extras.ref — should NOT be delivered
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        {
          name: 'reaction', data: 'also-has-ref',
          extras: { 'ref' => { 'timeserial' => 'xyz789@1700000000000-0', 'type' => 'com.ably.reaction' } }
        }
      ]
    )

    process_pending_events

    # Only messages without extras.ref should be delivered
    expect(filtered_messages.length).to eq(2)
    expect(filtered_messages[0].name).to eq('plain')
    expect(filtered_messages[0].data).to eq('no-extras')
    expect(filtered_messages[1].name).to eq('annotated')
    expect(filtered_messages[1].data).to eq('extras-no-ref')
    close_client(client)
  end

  # UTS: realtime/unit/RTL22c/filter-multiple-criteria-0
  it 'RTL22c - Subscribe with MessageFilter matching multiple criteria (name + refType)' do
    channel_name = "test-RTL22c-multi-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    filtered_messages = []
    filter = Ably::Models::MessageFilter.new(name: 'comment', ref_type: 'com.ably.reply')
    channel.subscribe(filter) { |message| filtered_messages << message }

    # Message matching BOTH name AND refType — should be delivered
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        {
          name: 'comment', data: 'both-match',
          extras: { 'ref' => { 'timeserial' => 'abc@1700000000000-0', 'type' => 'com.ably.reply' } }
        }
      ]
    )

    # Message matching name but NOT refType — should NOT be delivered
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        {
          name: 'comment', data: 'name-only',
          extras: { 'ref' => { 'timeserial' => 'def@1700000000000-0', 'type' => 'com.ably.reaction' } }
        }
      ]
    )

    # Message matching refType but NOT name — should NOT be delivered
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        {
          name: 'update', data: 'type-only',
          extras: { 'ref' => { 'timeserial' => 'ghi@1700000000000-0', 'type' => 'com.ably.reply' } }
        }
      ]
    )

    # Message matching NEITHER — should NOT be delivered
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'update', data: 'neither' }]
    )

    # Another message matching BOTH — should be delivered
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        {
          name: 'comment', data: 'both-match-2',
          extras: { 'ref' => { 'timeserial' => 'jkl@1700000000000-0', 'type' => 'com.ably.reply' } }
        }
      ]
    )

    process_pending_events

    # Only messages matching ALL criteria (name == "comment" AND refType == "com.ably.reply")
    expect(filtered_messages.length).to eq(2)
    expect(filtered_messages[0].data).to eq('both-match')
    expect(filtered_messages[1].data).to eq('both-match-2')
    close_client(client)
  end

  # UTS: realtime/unit/RTL22a/filter-matching-clientid-2
  it 'RTL22a, MFI2e - Subscribe with MessageFilter matching clientId' do
    channel_name = "test-RTL22a-clientid-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    filtered_messages = []
    filter = Ably::Models::MessageFilter.new(client_id: 'user-42')
    channel.subscribe(filter) { |message| filtered_messages << message }

    # Message with matching clientId
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'chat', data: 'hello', client_id: 'user-42' }]
    )

    # Message with different clientId — should NOT be delivered
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'chat', data: 'hi', client_id: 'user-99' }]
    )

    # Message with no clientId — should NOT be delivered
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'system', data: 'broadcast' }]
    )

    # Another message with matching clientId
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [{ name: 'chat', data: 'world', client_id: 'user-42' }]
    )

    process_pending_events

    expect(filtered_messages.length).to eq(2)
    expect(filtered_messages[0].data).to eq('hello')
    expect(filtered_messages[0].client_id).to eq('user-42')
    expect(filtered_messages[1].data).to eq('world')
    expect(filtered_messages[1].client_id).to eq('user-42')
    close_client(client)
  end
end
