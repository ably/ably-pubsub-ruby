# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_patch_message.md in ably/specification.
#
# Spec points: RTL32, RTL32b, RTL32b1, RTL32d, RTL32f, RTL32g, MPD3, MPD3e, MPD4, MPD4a,
# TM2v, TM9
#
# ably-ruby 2.x has no patch_message, MESSAGE_PATCH or Message.applyPatch. The tests use the
# names the REST tests chose: Channel#patch_message (blocking until the ACK, with the
# signature of update_message), Message#patches, Message::ACTION.MessagePatch and
# Message.apply_patch(message, patch). MessagePatches and its operations are written as
# Hashes when sent, as in the REST tests. toJson on a message the client sent is the
# decoded wire Hash, +to_h+.
#
# Every ACK here carries +res: { serials: [...] }+, a single object, where TR4s makes +res+
# an Array of PublishResult. It is sent as written; the test that reads the result from it
# is gated as a specification error.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_patch_message' do
  let(:message_action) { Ably::Models::Message::ACTION }

  # UTS: realtime/unit/RTL32b1/patch-message-action-0
  # NOTE: the ACK sends res as one object, { serials: [...] }, where TR4s makes it an Array
  # of PublishResult (ably/specification#622). ably-ruby reads a lone object as the first
  # message's result, so the test runs as written.
  it 'RTL32b, RTL32b1, RTL32d - patchMessage sends MESSAGE ProtocolMessage with action MESSAGE_PATCH' do
    channel_name = "test-RTL32-patch-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        captured_messages << msg
        if msg.action == :message
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: { serials: ['version-serial-1'] }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    result = channel.patch_message(
      Ably::Models::Message.new(
        serial: 'msg-serial-1',
        patches: {
          data: [{ op: 'append', path: '/text', data: 'lo' }],
          extras: { headers: [{ op: 'set', key: 'status', value: 'complete' }] }
        }
      )
    )

    message_pm = captured_messages.reverse.find { |pm| pm.action == :message }
    expect(message_pm).not_to be_nil

    expect(message_pm.channel).to eq(channel_name)
    expect(message_pm.messages.length).to eq(1)

    msg = message_pm.messages[0].to_h
    expect(msg['action']).to eq(6) # MESSAGE_PATCH numeric value
    expect(msg['serial']).to eq('msg-serial-1')
    expect(msg['patches']['data']).to eq([{ 'op' => 'append', 'path' => '/text', 'data' => 'lo' }])
    expect(msg['patches']['extras']['headers']).to eq([{ 'op' => 'set', 'key' => 'status', 'value' => 'complete' }])

    expect(result).to be_a(Ably::Models::UpdateDeleteResult)
    expect(result.version_serial).to eq('version-serial-1')

    # The patch was sent without attaching the channel
    expect(captured_messages.any? { |pm| pm.action == :attach }).to be(false)
    expect(channel.state).to eq(:initialized)
    close_client(client)
  end

  # UTS: realtime/unit/RTL32f/patch-values-encoded-0
  it 'RTL32f - patch operation values encoded per MPD3' do
    channel_name = "test-RTL32f-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        captured_messages << msg
        if msg.action == :message
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1,
            res: { serials: ['version-serial-1'] }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.patch_message(
      Ably::Models::Message.new(
        serial: 's1',
        patches: {
          data: [
            { op: 'set', path: '/obj', data: { 'b' => 1 } },
            { op: 'set', path: '/name', data: 'text' },
            { op: 'set', path: '/done', data: true },
            { op: 'append', data: Base64.decode64('AQI=') }
          ]
        }
      )
    )

    message_pm = captured_messages.reverse.find { |pm| pm.action == :message }

    ops = message_pm.messages[0].to_h['patches']['data']
    expect(JSON.parse(ops[0]['data'])).to eq('b' => 1)
    expect(ops[0]['encoding']).to eq('json')
    expect(ops[1]).to eq('op' => 'set', 'path' => '/name', 'data' => 'text')
    expect(ops[2]['data']).to eq('true')
    expect(ops[2]['encoding']).to eq('json')
    expect(ops[3]).to eq('op' => 'append', 'data' => 'AQI=', 'encoding' => 'base64')
    close_client(client)
  end

  # UTS: realtime/unit/RTL32g/patch-encrypted-channel-rejected-0
  it 'RTL32g - patchMessage fails on a channel with a cipher' do
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        captured_messages << msg
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(
      "test-RTL32g-#{random_id}",
      cipher: { key: Base64.decode64('WUP6u0K7MXI5Zeo0VppPwg=='), algorithm: 'aes', mode: 'cbc' }
    )

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect {
      channel.patch_message(
        Ably::Models::Message.new(
          serial: 's1',
          patches: { data: [{ op: 'append', path: '/text', data: 'x' }] }
        )
      )
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40000)
      expect(error.status).to eq(400)
    }

    # NOTE: the specification asserts at once. Processing pending events first makes sure a
    # MESSAGE the client had queued would have reached the mock.
    process_pending_events
    expect(captured_messages.any? { |pm| pm.action == :message }).to be(false)
    close_client(client)
  end

  # UTS: realtime/unit/MPD4/patch-received-decoded-0
  it 'MPD4, TM2v - received MESSAGE_PATCH is decoded and delivered to subscribers' do
    channel_name = "test-MPD4-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, use_binary_protocol: false)
    channel = client.channels.get(channel_name)
    received = []

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.subscribe { |msg| received << msg }

    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'conn:0',
      timestamp: 1700000002000,
      messages: [{
        'action' => 6,
        'serial' => 'msg-serial-1',
        'version' => { 'serial' => 'version-serial-2', 'timestamp' => 1700000002000 },
        'patches' => {
          'data' => [
            { 'op' => 'set', 'path' => '/a', 'data' => '{"b":1}', 'encoding' => 'json' },
            { 'op' => 'set', 'path' => '/c', 'data' => 'plain' },
            { 'op' => 'append', 'path' => '/d', 'data' => 'text' }
          ],
          'extras' => { 'headers' => [{ 'op' => 'set', 'key' => 'status', 'value' => 'complete' }] }
        }
      }]
    )
    await_condition('1 message received') { received.length == 1 }

    msg = received[0]
    expect(msg.action).to eq(message_action.MessagePatch)
    expect(msg.serial).to eq('msg-serial-1')
    expect(msg.version.serial).to eq('version-serial-2')

    ops = msg.patches.data
    expect(ops.length).to eq(3)

    # MPD4a — JSON value stays as JSON text
    expect(ops[0].op).to eq('set')
    expect(ops[0].path).to eq('/a')
    expect(ops[0].data).to eq('{"b":1}')
    expect(ops[0].encoding).to eq('json')

    # MPD4 — a string without an encoding is left as it is
    expect(ops[1].data).to eq('plain')
    expect(ops[1].encoding.nil? || ops[1].encoding == '').to be(true)

    expect(ops[2].data).to eq('text')
    expect(ops[2].encoding.nil? || ops[2].encoding == '').to be(true)

    expect(msg.patches.extras.headers[0].op).to eq('set')
    expect(msg.patches.extras.headers[0].key).to eq('status')
    expect(msg.patches.extras.headers[0].value).to eq('complete')
    close_client(client)
  end

  # UTS: realtime/unit/TM9/subscriber-applies-patch-0
  it 'TM9 - subscriber keeps its message up to date with Message.applyPatch' do
    channel_name = "test-TM9-subscriber-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    patched_message = nil
    patches_applied = 0

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.subscribe do |msg|
      if msg.action == message_action.MessageCreate
        patched_message = msg
      elsif msg.action == message_action.MessagePatch
        patched_message = Ably::Models::Message.apply_patch(patched_message, msg)
        patches_applied += 1
      end
    end

    send_message = lambda do |msg_serial, wire_message|
      mock_ws.active_connection.send_to_client(
        action: :message,
        channel: channel_name,
        id: 'conn:' + msg_serial,
        timestamp: 1700000000000,
        messages: [wire_message]
      )
    end

    send_message.call('0', {
      'action' => 0,
      'serial' => 'msg-serial-1',
      'clientId' => 'author',
      'name' => 'reply',
      'data' => '{"text":"Hel","toolCalls":[]}',
      'encoding' => 'json'
    })
    send_message.call('1', {
      'action' => 6,
      'serial' => 'msg-serial-1',
      'clientId' => 'patcher',
      'version' => { 'serial' => 'version-serial-2', 'timestamp' => 1700000001000 },
      'patches' => { 'data' => [{ 'op' => 'append', 'path' => '/text', 'data' => 'lo' }] }
    })
    send_message.call('2', {
      'action' => 6,
      'serial' => 'msg-serial-1',
      'version' => { 'serial' => 'version-serial-3', 'timestamp' => 1700000002000 },
      'patches' => {
        'data' => [{ 'op' => 'set', 'path' => '/toolCalls/-', 'data' => '{"name":"search"}', 'encoding' => 'json' }],
        'extras' => { 'headers' => [{ 'op' => 'set', 'key' => 'status', 'value' => 'complete' }] }
      }
    })
    await_condition('2 patches applied') { patches_applied == 2 }

    expect(patched_message.action).to eq(message_action.MessageUpdate)
    expect(patched_message.serial).to eq('msg-serial-1')
    expect(patched_message.version.serial).to eq('version-serial-3')
    expect(patched_message.data).to eq('text' => 'Hello', 'toolCalls' => [{ 'name' => 'search' }])
    expect(patched_message.extras['headers']).to eq('status' => 'complete')

    # Kept from the MESSAGE_CREATE, not taken from the patches
    expect(patched_message.client_id).to eq('author')
    expect(patched_message.name).to eq('reply')
    close_client(client)
  end
end
