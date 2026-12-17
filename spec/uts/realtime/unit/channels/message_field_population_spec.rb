# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/message_field_population.md in ably/specification.
#
# Spec points: TM2a, TM2c, TM2f
#
# Each test subscribes in its setup, before the client connects, on a channel that attaches
# on subscribe (TB4). subscribe blocks until that implicit attach completes, so it runs in
# in_background.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/message_field_population' do
  # UTS: realtime/unit/TM2a/id-from-protocol-message-0
  it 'TM2a - Message id populated from ProtocolMessage id and index' do
    channel_name = "test-TM2a-id-#{random_id}"

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)
    subscriber = in_background { channel.subscribe { |msg| received_messages << msg } }
    await_blocked(subscriber)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Send a ProtocolMessage with 3 messages that have no id field.
    # The ProtocolMessage itself has id "connId:serial".
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'abc123:5',
      connection_id: 'abc123',
      timestamp: 1700000000000,
      messages: [
        { name: 'first', data: 'a' },
        { name: 'second', data: 'b' },
        { name: 'third', data: 'c' }
      ]
    )

    await_condition('3 messages to be received') { received_messages.length == 3 }

    # Each message id is computed as protocolMessageId:index
    expect(received_messages[0].id).to eq('abc123:5:0')
    expect(received_messages[1].id).to eq('abc123:5:1')
    expect(received_messages[2].id).to eq('abc123:5:2')
    close_client(client)
  end

  # UTS: realtime/unit/TM2a/existing-id-not-overwritten-1
  it 'TM2a - Message with existing id is not overwritten' do
    channel_name = "test-TM2a-existing-#{random_id}"

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)
    subscriber = in_background { channel.subscribe { |msg| received_messages << msg } }
    await_blocked(subscriber)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Message already has its own id — should not be overwritten
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'proto-id:0',
      messages: [
        { id: 'my-custom-id', name: 'msg', data: 'hello' }
      ]
    )

    await_condition('1 message to be received') { received_messages.length == 1 }

    expect(received_messages[0].id).to eq('my-custom-id')
    close_client(client)
  end

  # UTS: realtime/unit/TM2a/no-id-without-protocol-id-2
  it 'TM2a - No id when ProtocolMessage has no id' do
    channel_name = "test-TM2a-no-proto-id-#{random_id}"

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)
    subscriber = in_background { channel.subscribe { |msg| received_messages << msg } }
    await_blocked(subscriber)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # ProtocolMessage has no id field — messages should not get computed ids
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      connection_id: 'abc123',
      messages: [
        { name: 'msg', data: 'hello' }
      ]
    )

    await_condition('1 message to be received') { received_messages.length == 1 }

    expect(received_messages[0].id).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/TM2c/connectionid-from-protocol-0
  it 'TM2c - Message connectionId populated from ProtocolMessage' do
    channel_name = "test-TM2c-connId-#{random_id}"

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)
    subscriber = in_background { channel.subscribe { |msg| received_messages << msg } }
    await_blocked(subscriber)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Message has no connectionId — should inherit from ProtocolMessage
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg:0',
      connection_id: 'server-conn-xyz',
      messages: [
        { name: 'msg', data: 'hello' }
      ]
    )

    await_condition('1 message to be received') { received_messages.length == 1 }

    expect(received_messages[0].connection_id).to eq('server-conn-xyz')
    close_client(client)
  end

  # UTS: realtime/unit/TM2c/existing-connectionid-kept-1
  it 'TM2c - Message with existing connectionId is not overwritten' do
    channel_name = "test-TM2c-existing-#{random_id}"

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)
    subscriber = in_background { channel.subscribe { |msg| received_messages << msg } }
    await_blocked(subscriber)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Message already has its own connectionId — should not be overwritten
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg:0',
      connection_id: 'proto-conn',
      messages: [
        { connection_id: 'msg-conn', name: 'msg', data: 'hello' }
      ]
    )

    await_condition('1 message to be received') { received_messages.length == 1 }

    expect(received_messages[0].connection_id).to eq('msg-conn')
    close_client(client)
  end

  # UTS: realtime/unit/TM2f/timestamp-from-protocol-0
  it 'TM2f - Message timestamp populated from ProtocolMessage' do
    channel_name = "test-TM2f-timestamp-#{random_id}"

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)
    subscriber = in_background { channel.subscribe { |msg| received_messages << msg } }
    await_blocked(subscriber)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Message has no timestamp — should inherit from ProtocolMessage
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg:0',
      timestamp: 1700000000000,
      messages: [
        { name: 'msg', data: 'hello' }
      ]
    )

    await_condition('1 message to be received') { received_messages.length == 1 }

    expect(as_ms(received_messages[0].timestamp)).to eq(1700000000000)
    close_client(client)
  end

  # UTS: realtime/unit/TM2f/existing-timestamp-kept-1
  it 'TM2f - Message with existing timestamp is not overwritten' do
    channel_name = "test-TM2f-existing-#{random_id}"

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)
    subscriber = in_background { channel.subscribe { |msg| received_messages << msg } }
    await_blocked(subscriber)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Message already has its own timestamp — should not be overwritten
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg:0',
      timestamp: 1700000000000,
      messages: [
        { timestamp: 1600000000000, name: 'msg', data: 'hello' }
      ]
    )

    await_condition('1 message to be received') { received_messages.length == 1 }

    expect(as_ms(received_messages[0].timestamp)).to eq(1600000000000)
    close_client(client)
  end

  # UTS: realtime/unit/TM2a/all-fields-populated-together-3
  it 'TM2a, TM2c, TM2f - All fields populated together' do
    channel_name = "test-TM2-all-fields-#{random_id}"

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)
    subscriber = in_background { channel.subscribe { |msg| received_messages << msg } }
    await_blocked(subscriber)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # ProtocolMessage with all parent fields set, messages with none
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'connId:7',
      connection_id: 'connId',
      timestamp: 1700000000000,
      messages: [
        { name: 'first', data: 'a' },
        { name: 'second', data: 'b' }
      ]
    )

    await_condition('2 messages to be received') { received_messages.length == 2 }

    # First message
    expect(received_messages[0].id).to eq('connId:7:0')
    expect(received_messages[0].connection_id).to eq('connId')
    expect(as_ms(received_messages[0].timestamp)).to eq(1700000000000)
    expect(received_messages[0].name).to eq('first')
    expect(received_messages[0].data).to eq('a')

    # Second message — same connectionId and timestamp, different id index
    expect(received_messages[1].id).to eq('connId:7:1')
    expect(received_messages[1].connection_id).to eq('connId')
    expect(as_ms(received_messages[1].timestamp)).to eq(1700000000000)
    expect(received_messages[1].name).to eq('second')
    expect(received_messages[1].data).to eq('b')
    close_client(client)
  end
end
