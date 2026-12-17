# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_update_delete_message.md in
# ably/specification.
#
# Spec points: RTL32, RTL32a, RTL32b, RTL32b1, RTL32b2, RTL32c, RTL32d, RTL32e
#
# update_message, delete_message and append_message keep their 2.x signature,
# (message, operation = nil, params = {}), and block until the ACK or NACK. The mock
# answers every MESSAGE at once, so each is called directly. A MessageOperation is an
# Ably::Models::MessageOperation, as in the REST tests.
#
# Every ACK in this specification carries +res: { serials: [...] }+, a single object,
# where TR4s makes +res+ an Array of PublishResult. It is sent as written; only the test
# that reads the result from it (RTL32d) is gated as a specification error.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_update_delete_message' do
  # UTS: realtime/unit/RTL32b/update-message-action-0
  it 'RTL32b, RTL32b1 - updateMessage sends MESSAGE ProtocolMessage with action MESSAGE_UPDATE' do
    channel_name = "test-RTL32-update-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        captured_messages << msg
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish)
          )
        elsif msg.action == :message
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: { serials: ['version-serial-1'] }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.update_message(
      Ably::Models::Message.new(serial: 'msg-serial-1', name: 'updated', data: 'new-data')
    )

    # Find the MESSAGE ProtocolMessage (not the ATTACH)
    message_pm = captured_messages.reverse.find { |pm| pm.action == :message }
    expect(message_pm).not_to be_nil

    expect(message_pm.channel).to eq(channel_name)
    expect(message_pm.messages.length).to eq(1)

    msg = message_pm.messages[0]
    expect(msg.action).to eq(1) # MessageAction.MESSAGE_UPDATE
    expect(msg.serial).to eq('msg-serial-1')
    expect(msg.name).to eq('updated')
    expect(msg.data).to eq('new-data')
    close_client(client)
  end

  # UTS: realtime/unit/RTL32b/delete-message-action-1
  it 'RTL32b, RTL32b1 - deleteMessage sends MESSAGE ProtocolMessage with action MESSAGE_DELETE' do
    channel_name = "test-RTL32-delete-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        captured_messages << msg
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish)
          )
        elsif msg.action == :message
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: { serials: ['version-serial-1'] }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.delete_message(
      Ably::Models::Message.new(serial: 'msg-serial-1')
    )

    message_pm = captured_messages.reverse.find { |pm| pm.action == :message }
    expect(message_pm).not_to be_nil

    msg = message_pm.messages[0]
    expect(msg.action).to eq(2) # MessageAction.MESSAGE_DELETE
    expect(msg.serial).to eq('msg-serial-1')
    close_client(client)
  end

  # UTS: realtime/unit/RTL32b/append-message-action-2
  it 'RTL32b, RTL32b1 - appendMessage sends MESSAGE ProtocolMessage with action MESSAGE_APPEND' do
    channel_name = "test-RTL32-append-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        captured_messages << msg
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish)
          )
        elsif msg.action == :message
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: { serials: ['version-serial-1'] }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.append_message(
      Ably::Models::Message.new(serial: 'msg-serial-1', data: 'appended-data'),
      Ably::Models::MessageOperation.new(description: 'appended content')
    )

    message_pm = captured_messages.reverse.find { |pm| pm.action == :message }
    expect(message_pm).not_to be_nil

    msg = message_pm.messages[0]
    expect(msg.action).to eq(5) # MessageAction.MESSAGE_APPEND
    expect(msg.serial).to eq('msg-serial-1')
    expect(msg.data).to eq('appended-data')
    close_client(client)
  end

  # UTS: realtime/unit/RTL32b2/version-from-operation-0
  it 'RTL32b2 - version field set from MessageOperation' do
    channel_name = "test-RTL32b2-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        captured_messages << msg
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish)
          )
        elsif msg.action == :message
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: { serials: ['version-serial-1'] }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # With operation
    channel.update_message(
      Ably::Models::Message.new(serial: 'msg-serial-1', data: 'v2'),
      Ably::Models::MessageOperation.new(
        description: 'edited content',
        metadata: { 'reason' => 'typo' }
      )
    )

    # Without operation
    channel.update_message(
      Ably::Models::Message.new(serial: 'msg-serial-2', data: 'v2')
    )

    message_pms = captured_messages.select { |pm| pm.action == :message }
    expect(message_pms.length).to eq(2)

    # With operation: version field present
    msg_with_op = message_pms[0].messages[0]
    expect(msg_with_op.version).not_to be_nil
    expect(msg_with_op.version.description).to eq('edited content')
    expect(msg_with_op.version.metadata['reason']).to eq('typo')

    # Without operation: version field absent
    msg_without_op = message_pms[1].messages[0]
    expect(msg_without_op.version).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTL32c/no-message-mutation-0
  it 'RTL32c - does not mutate user-supplied Message' do
    channel_name = "test-RTL32c-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish)
          )
        elsif msg.action == :message
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: { serials: ['version-serial-1'] }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    original_message = Ably::Models::Message.new(serial: 'msg-serial-1', name: 'original', data: 'original-data')
    channel.update_message(original_message)

    # Original message unchanged
    expect(original_message.name).to eq('original')
    expect(original_message.data).to eq('original-data')
    expect(original_message.serial).to eq('msg-serial-1')
    expect(original_message.action).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTL32d/ack-returns-result-0
  # NOTE: the ACK sends res as one object, { serials: [...] }, where TR4s makes it an Array
  # of PublishResult (ably/specification#622). ably-ruby reads a lone object as the first
  # message's result, so the test runs as written.
  it 'RTL32d - returns UpdateDeleteResult from ACK' do
    channel_name = "test-RTL32d-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish)
          )
        elsif msg.action == :message
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: { serials: ['01770000000000-000@abcdef:000'] }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    result = channel.update_message(
      Ably::Models::Message.new(serial: 'msg-serial-1', data: 'updated')
    )

    expect(result).to be_a(Ably::Models::UpdateDeleteResult)
    expect(result.version_serial).to eq('01770000000000-000@abcdef:000')
    close_client(client)
  end

  # UTS: realtime/unit/RTL32d/nack-returns-error-1
  it 'RTL32d - NACK returns error' do
    channel_name = "test-RTL32d-nack-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish)
          )
        elsif msg.action == :message
          mock_ws.active_connection.send_to_client(
            action: :nack,
            msg_serial: msg.msg_serial,
            count: 1,
            error: { code: 40160, message: 'Not permitted' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    expect {
      channel.update_message(
        Ably::Models::Message.new(serial: 'msg-serial-1', data: 'updated')
      )
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40160)
    }
    close_client(client)
  end

  # UTS: realtime/unit/RTL32e/params-in-protocol-message-0
  it 'RTL32e - params sent in ProtocolMessage.params' do
    channel_name = "test-RTL32e-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        captured_messages << msg
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish)
          )
        elsif msg.action == :message
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: { serials: ['version-serial-1'] }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.update_message(
      Ably::Models::Message.new(serial: 'msg-serial-1', data: 'v2'),
      nil,
      { 'key1' => 'value1', 'key2' => 'value2' }
    )

    message_pm = captured_messages.reverse.find { |pm| pm.action == :message }
    expect(message_pm).not_to be_nil

    expect(message_pm.params['key1']).to eq('value1')
    expect(message_pm.params['key2']).to eq('value2')
    close_client(client)
  end

  # UTS: realtime/unit/RTL32a/serial-validation-required-0
  it 'RTL32a - serial validation' do
    channel_name = "test-RTL32a-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish)
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Empty serial
    expect {
      channel.update_message(
        Ably::Models::Message.new(serial: '', data: 'v2')
      )
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40003)
    }

    # Null serial (if applicable in language)
    expect {
      channel.delete_message(
        Ably::Models::Message.new(data: 'v2')
      )
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40003)
    }
    close_client(client)
  end
end
