# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_delta_decoding.md in ably/specification.
#
# Spec points: RTL18, RTL18a, RTL18b, RTL18c, RTL19, RTL19a, RTL19b, RTL19c, RTL20, RTL21,
# PC3, PC3a
#
# The vcdiff decoder is given as the client option +plugins: { vcdiff: decoder }+, as the
# specification writes it; ably-ruby 2.x has no plugin option and no vcdiff support. The
# decoder is any object with VD2a's +decode(delta, base)+, taking and returning bytes
# (ASCII-8BIT Strings). The mocks are UTS::MockVCDiffEncoder, UTS::MockVCDiffDecoder and
# UTS::FailingMockVCDiffDecoder from spec/uts/helpers/mock_vcdiff.rb.
#
# The specification's transport note asks JSON transports to base64-encode binary deltas.
# Only RTL19a sends a binary delta, and it already does. The other deltas are the mock's
# text form, which both JSON and msgpack carry as a String, so they are sent as written.
#
# Where the specification subscribes during setup, before connecting, the subscribe runs
# in the background: it blocks until the channel is attached, which happens only after
# the test connects. Its thread is joined once the test's own attach has returned, so the
# listener is known to be registered before any message is sent.

require 'uts/uts_helper'
require 'uts/helpers/mock_vcdiff'

RSpec.describe 'UTS realtime/unit/channels/channel_delta_decoding' do
  # UTS: realtime/unit/RTL21/ascending-index-order-0
  it 'RTL21 - Messages in array decoded in ascending index order' do
    channel_name = "test-RTL21-order-#{random_id}"
    encoder = UTS::MockVCDiffEncoder.new
    decoder = UTS::MockVCDiffDecoder.new

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, plugins: { vcdiff: decoder })
    channel = client.channels.get(channel_name)
    subscribed = in_background { channel.subscribe { |msg| received_messages << msg } }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    subscribed.value

    # Send a ProtocolMessage with 3 messages:
    # - msg-1: non-delta (establishes base)
    # - msg-2: delta referencing msg-1
    # - msg-3: delta referencing msg-2
    # This only works if messages are decoded in order [0], [1], [2]

    base_data = 'first message'
    second_data = 'second message'
    third_data = 'third message'

    delta_1_to_2 = encoder.encode(base_data, second_data)
    delta_2_to_3 = encoder.encode(second_data, third_data)

    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'serial:0',
      messages: [
        {
          id: 'serial:0',
          data: base_data,
          encoding: nil
        },
        {
          id: 'serial:1',
          data: delta_1_to_2,
          encoding: 'vcdiff',
          extras: { delta: { from: 'serial:0', format: 'vcdiff' } }
        },
        {
          id: 'serial:2',
          data: delta_2_to_3,
          encoding: 'vcdiff',
          extras: { delta: { from: 'serial:1', format: 'vcdiff' } }
        }
      ]
    )

    await_condition('3 messages received') { received_messages.length == 3 }

    expect(received_messages[0].data).to eq('first message')
    expect(received_messages[1].data).to eq('second message')
    expect(received_messages[2].data).to eq('third message')
    close_client(client)
  end

  # UTS: realtime/unit/RTL19b/stores-base-payload-0
  it 'RTL19b - Non-delta message stores base payload' do
    channel_name = "test-RTL19b-base-#{random_id}"
    encoder = UTS::MockVCDiffEncoder.new
    decoder = UTS::MockVCDiffDecoder.new

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, plugins: { vcdiff: decoder })
    channel = client.channels.get(channel_name)
    subscribed = in_background { channel.subscribe { |msg| received_messages << msg } }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    subscribed.value

    # Send non-delta message to establish base
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-1:0',
      messages: [
        {
          id: 'msg-1:0',
          data: 'base payload',
          encoding: nil
        }
      ]
    )

    await_condition('1 message received') { received_messages.length == 1 }

    # Send delta referencing the base
    delta = encoder.encode('base payload', 'updated payload')

    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-2:0',
      messages: [
        {
          id: 'msg-2:0',
          data: delta,
          encoding: 'vcdiff',
          extras: { delta: { from: 'msg-1:0', format: 'vcdiff' } }
        }
      ]
    )

    await_condition('2 messages received') { received_messages.length == 2 }

    expect(received_messages[0].data).to eq('base payload')
    expect(received_messages[1].data).to eq('updated payload')
    close_client(client)
  end

  # UTS: realtime/unit/RTL19b/json-wire-form-base-1
  it 'RTL19b - JSON-encoded non-delta message stores wire-form base payload' do
    channel_name = "test-RTL19b-json-base-#{random_id}"
    encoder = UTS::MockVCDiffEncoder.new
    decoder = UTS::MockVCDiffDecoder.new

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, plugins: { vcdiff: decoder })
    channel = client.channels.get(channel_name)
    subscribed = in_background { channel.subscribe { |msg| received_messages << msg } }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    subscribed.value

    # Send a non-delta message with JSON encoding.
    # The wire data is a JSON string; after decoding, the subscriber sees a Map.
    # The base payload stored for delta decoding should be the JSON string,
    # not the parsed Map.
    json_string = '{"foo":"bar","count":1}'

    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-1:0',
      messages: [
        {
          id: 'msg-1:0',
          data: json_string,
          encoding: 'json'
        }
      ]
    )

    await_condition('1 message received') { received_messages.length == 1 }

    # Send a delta referencing the JSON string base.
    # The delta is computed against the JSON string, not the parsed object.
    new_json_string = '{"foo":"baz","count":2}'
    delta = encoder.encode(json_string, new_json_string)

    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-2:0',
      messages: [
        {
          id: 'msg-2:0',
          data: delta,
          encoding: 'utf-8/vcdiff',
          extras: { delta: { from: 'msg-1:0', format: 'vcdiff' } }
        }
      ]
    )

    await_condition('2 messages received') { received_messages.length == 2 }

    # First message: subscriber receives the parsed JSON object
    expect(received_messages[0].data).to eq('foo' => 'bar', 'count' => 1)

    # Second message: delta decoded against JSON string base, then utf-8 decoded
    # to produce the new JSON string, which is delivered as-is (no json encoding
    # step in the delta message's encoding)
    expect(received_messages[1].data).to eq(new_json_string)
    close_client(client)
  end

  # UTS: realtime/unit/RTL19a/base64-decoded-before-store-0
  it 'RTL19a - Base64 encoding step decoded before storing base payload' do
    channel_name = "test-RTL19a-base64-#{random_id}"
    encoder = UTS::MockVCDiffEncoder.new
    decoder = UTS::MockVCDiffDecoder.new

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, plugins: { vcdiff: decoder })
    channel = client.channels.get(channel_name)
    subscribed = in_background { channel.subscribe { |msg| received_messages << msg } }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    subscribed.value

    # The base payload is binary data [0x48, 0x65, 0x6C, 0x6C, 0x6F] ("Hello")
    # Sent as base64-encoded string
    base_binary = [0x48, 0x65, 0x6C, 0x6C, 0x6F].pack('C*')
    base_as_base64 = 'SGVsbG8='

    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-1:0',
      messages: [
        {
          id: 'msg-1:0',
          data: base_as_base64,
          encoding: 'base64'
        }
      ]
    )

    await_condition('1 message received') { received_messages.length == 1 }

    # Now send a delta that references the binary base payload
    new_binary = [0x57, 0x6F, 0x72, 0x6C, 0x64].pack('C*') # "World"
    delta = encoder.encode(base_binary, new_binary)

    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-2:0',
      messages: [
        {
          id: 'msg-2:0',
          data: Base64.strict_encode64(delta),
          encoding: 'vcdiff/base64',
          extras: { delta: { from: 'msg-1:0', format: 'vcdiff' } }
        }
      ]
    )

    await_condition('2 messages received') { received_messages.length == 2 }

    # First message decoded from base64 to binary
    expect(received_messages[0].data).to eq(base_binary)

    # Second message delta-decoded using the binary base, then delivered as binary
    expect(received_messages[1].data).to eq(new_binary)
    close_client(client)
  end

  # UTS: realtime/unit/RTL19c/delta-result-becomes-base-0
  it 'RTL19c - Delta application result stored as new base payload' do
    channel_name = "test-RTL19c-chain-#{random_id}"
    encoder = UTS::MockVCDiffEncoder.new
    decoder = UTS::MockVCDiffDecoder.new

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, plugins: { vcdiff: decoder })
    channel = client.channels.get(channel_name)
    subscribed = in_background { channel.subscribe { |msg| received_messages << msg } }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    subscribed.value

    # Message 1: non-delta, establishes base
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-1:0',
      messages: [
        {
          id: 'msg-1:0',
          data: 'value-A',
          encoding: nil
        }
      ]
    )

    await_condition('1 message received') { received_messages.length == 1 }

    # Message 2: delta from msg-1 to value-B
    delta_a_to_b = encoder.encode('value-A', 'value-B')

    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-2:0',
      messages: [
        {
          id: 'msg-2:0',
          data: delta_a_to_b,
          encoding: 'vcdiff',
          extras: { delta: { from: 'msg-1:0', format: 'vcdiff' } }
        }
      ]
    )

    await_condition('2 messages received') { received_messages.length == 2 }

    # Message 3: delta from msg-2 to value-C
    # This verifies the base was updated to value-B after decoding msg-2
    delta_b_to_c = encoder.encode('value-B', 'value-C')

    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-3:0',
      messages: [
        {
          id: 'msg-3:0',
          data: delta_b_to_c,
          encoding: 'vcdiff',
          extras: { delta: { from: 'msg-2:0', format: 'vcdiff' } }
        }
      ]
    )

    await_condition('3 messages received') { received_messages.length == 3 }

    expect(received_messages[0].data).to eq('value-A')
    expect(received_messages[1].data).to eq('value-B')
    expect(received_messages[2].data).to eq('value-C')
    close_client(client)
  end

  # UTS: realtime/unit/RTL20/mismatched-id-triggers-recovery-0
  it 'RTL20 - Delta with mismatched base message ID triggers recovery' do
    channel_name = "test-RTL20-mismatch-#{random_id}"
    encoder = UTS::MockVCDiffEncoder.new
    decoder = UTS::MockVCDiffDecoder.new

    state_changes = []
    attach_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_messages << msg
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, plugins: { vcdiff: decoder })
    channel = client.channels.get(channel_name)
    channel.on { |change| state_changes << change }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Establish base with msg-1
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-1:0',
      channel_serial: 'serial-1',
      messages: [
        {
          id: 'msg-1:0',
          data: 'base payload',
          encoding: nil
        }
      ]
    )

    # Wait for message to be processed
    # NOTE: the specification yields to the event loop (Future.delayed(Duration.zero)).
    process_pending_events

    # Clear state tracking from initial attach
    state_changes.clear
    initial_attach_count = attach_messages.length

    # Send delta that references wrong message ID (msg-999 instead of msg-1)
    delta = encoder.encode('base payload', 'new payload')

    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-2:0',
      messages: [
        {
          id: 'msg-2:0',
          data: delta,
          encoding: 'vcdiff',
          extras: { delta: { from: 'msg-999:0', format: 'vcdiff' } }
        }
      ]
    )

    # RTL18c: channel transitions to ATTACHING and sends ATTACH
    # NOTE: the specification awaits channel.state == ATTACHING, but the mock answers the
    # recovery ATTACH at once, so by the time the client is idle the channel is ATTACHED
    # again. Waiting for the recorded ATTACHING change is the same wait without the race.
    await_condition('channel state ATTACHING') { state_changes.any? { |change| change.current == :attaching } }

    # RTL18c: A new ATTACH message was sent for recovery
    expect(attach_messages.length).to be > initial_attach_count

    # RTL18c: The ATTACH message includes channelSerial from previous message
    recovery_attach = attach_messages[attach_messages.length - 1]
    expect(recovery_attach.channel_serial).to eq('serial-1')

    # RTL18c: Channel state went to ATTACHING with error code 40018
    expect(state_changes.map(&:current)).to contain_in_order(:attaching)
    attaching_change = state_changes.find { |change| change.current == :attaching }
    expect(attaching_change.reason.code).to eq(40018)
    close_client(client)
  end

  # UTS: realtime/unit/RTL20/last-id-updated-on-decode-1
  it 'RTL20 - Last message ID updated after successful decode' do
    channel_name = "test-RTL20-id-update-#{random_id}"
    encoder = UTS::MockVCDiffEncoder.new
    decoder = UTS::MockVCDiffDecoder.new

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, plugins: { vcdiff: decoder })
    channel = client.channels.get(channel_name)
    subscribed = in_background { channel.subscribe { |msg| received_messages << msg } }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    subscribed.value

    # Send ProtocolMessage with 2 messages in the array
    # The last message ID should be stored as "serial:1" (the last in the array)
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'serial:0',
      messages: [
        {
          id: 'serial:0',
          data: 'first',
          encoding: nil
        },
        {
          id: 'serial:1',
          data: 'second',
          encoding: nil
        }
      ]
    )

    await_condition('2 messages received') { received_messages.length == 2 }

    # Now send a delta that references "serial:1" (the last message ID)
    # This should succeed because the stored ID matches
    delta = encoder.encode('second', 'third')

    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-2:0',
      messages: [
        {
          id: 'msg-2:0',
          data: delta,
          encoding: 'vcdiff',
          extras: { delta: { from: 'serial:1', format: 'vcdiff' } }
        }
      ]
    )

    await_condition('3 messages received') { received_messages.length == 3 }

    # The delta was decoded successfully, confirming the stored ID was "serial:1"
    expect(received_messages[0].data).to eq('first')
    expect(received_messages[1].data).to eq('second')
    expect(received_messages[2].data).to eq('third')
    close_client(client)
  end

  # UTS: realtime/unit/PC3/vcdiff-plugin-decodes-0
  it 'PC3, PC3a - VCDiff plugin decodes delta messages' do
    channel_name = "test-PC3-decode-#{random_id}"
    encoder = UTS::MockVCDiffEncoder.new

    # Use a wrapping decoder that records the arguments it receives
    decode_calls = []

    recording_decoder = UTS::MockVCDiffDecoder.new(
      on_decode: lambda do |delta, base|
        decode_calls << { delta: delta, base: base }
      end
    )

    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      plugins: { vcdiff: recording_decoder }
    )
    channel = client.channels.get(channel_name)
    subscribed = in_background { channel.subscribe { |msg| received_messages << msg } }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    subscribed.value

    # Send a string non-delta message (establishes string base payload)
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-1:0',
      messages: [
        {
          id: 'msg-1:0',
          data: 'hello world',
          encoding: nil
        }
      ]
    )

    await_condition('1 message received') { received_messages.length == 1 }

    # Send a delta message referencing the string base
    delta = encoder.encode('hello world', 'goodbye world')

    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-2:0',
      messages: [
        {
          id: 'msg-2:0',
          data: delta,
          encoding: 'vcdiff',
          extras: { delta: { from: 'msg-1:0', format: 'vcdiff' } }
        }
      ]
    )

    await_condition('2 messages received') { received_messages.length == 2 }

    # PC3: The decoder was called to decode the delta
    expect(decode_calls.length).to eq(1)

    # PC3a: The base argument was UTF-8 encoded to binary
    # "hello world" as UTF-8 bytes
    expect(decode_calls[0][:base]).to eq('hello world'.b)

    # PC3a: The delta argument is the raw delta payload
    expect(decode_calls[0][:delta]).to eq(delta)

    # The decoded message was delivered to the subscriber
    expect(received_messages[1].data).to eq('goodbye world')
    close_client(client)
  end

  # UTS: realtime/unit/PC3/no-plugin-fails-1
  it 'PC3 - No vcdiff plugin causes FAILED state',
     spec_error: 'features.md defines no FAILED state or 40019 for a missing vcdiff plugin (40019 is only for a ' \
                 'missing Objects plugin, RSL16b/RTL27b); an undecodable delta takes the RTL18 recovery (40018)' do
    channel_name = "test-PC3-no-plugin-#{random_id}"

    state_changes = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    # No vcdiff plugin registered
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)
    channel.on { |change| state_changes << change }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    process_pending_events
    state_changes.clear

    # Send a delta-encoded message without a vcdiff plugin registered
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-1:0',
      messages: [
        {
          id: 'msg-1:0',
          data: 'some-delta-data',
          encoding: 'vcdiff',
          extras: { delta: { from: 'msg-0:0', format: 'vcdiff' } }
        }
      ]
    )

    # Channel should transition to FAILED
    await_state(channel, :failed)

    # Channel is FAILED with error code 40019 (no vcdiff plugin)
    expect(channel.state).to eq(:failed)
    expect(channel.error_reason.code).to eq(40019)
    close_client(client)
  end

  # UTS: realtime/unit/RTL18/decode-failure-recovery-0
  it 'RTL18 - Decode failure triggers recovery (RTL18a, RTL18b, RTL18c)' do
    channel_name = "test-RTL18-recovery-#{random_id}"

    state_changes = []
    attach_messages = []
    received_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_messages << msg
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    # Use a decoder that always fails
    failing_decoder = UTS::FailingMockVCDiffDecoder.new

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      plugins: { vcdiff: failing_decoder }
    )
    channel = client.channels.get(channel_name)
    channel.on { |change| state_changes << change }
    subscribed = in_background { channel.subscribe { |msg| received_messages << msg } }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    subscribed.value

    # Establish base with a non-delta message first
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-1:0',
      channel_serial: 'serial-100',
      messages: [
        {
          id: 'msg-1:0',
          data: 'base payload',
          encoding: nil
        }
      ]
    )

    await_condition('1 message received') { received_messages.length == 1 }

    # Clear state tracking from initial attach
    state_changes.clear
    initial_attach_count = attach_messages.length

    # Send a delta message — the failing decoder will throw during decode
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-2:0',
      channel_serial: 'serial-200',
      messages: [
        {
          id: 'msg-2:0',
          data: 'fake-delta-payload',
          encoding: 'vcdiff',
          extras: { delta: { from: 'msg-1:0', format: 'vcdiff' } }
        }
      ]
    )

    # RTL18c: channel transitions to ATTACHING for recovery
    # NOTE: the specification awaits channel.state == ATTACHING, but the mock answers the
    # recovery ATTACH at once, so by the time the client is idle the channel is ATTACHED
    # again. Waiting for the recorded ATTACHING change is the same wait without the race.
    await_condition('channel state ATTACHING') { state_changes.any? { |change| change.current == :attaching } }

    # RTL18b: The failed delta message was NOT delivered to subscribers
    expect(received_messages.length).to eq(1)
    expect(received_messages[0].data).to eq('base payload')

    # RTL18c: A new ATTACH was sent for recovery
    expect(attach_messages.length).to be > initial_attach_count
    recovery_attach = attach_messages[attach_messages.length - 1]

    # RTL18c: The ATTACH includes channelSerial from the previous successful message
    expect(recovery_attach.channel_serial).to eq('serial-100')

    # RTL18c: Channel state went to ATTACHING with error code 40018
    expect(state_changes.map(&:current)).to contain_in_order(:attaching)
    attaching_change = state_changes.find { |change| change.current == :attaching }
    expect(attaching_change.reason.code).to eq(40018)
    close_client(client)
  end

  # UTS: realtime/unit/RTL18c/recovery-completes-on-attached-0
  it 'RTL18c - Recovery completes when server sends ATTACHED' do
    channel_name = "test-RTL18c-complete-#{random_id}"

    state_changes = []
    received_messages = []
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    # Use a decoder that fails on first call, then succeeds
    decode_attempt = 0
    conditional_decoder = UTS::MockVCDiffDecoder.new(
      on_decode: lambda do |_delta, _base|
        decode_attempt += 1
        raise 'Simulated decode failure' if decode_attempt == 1
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      plugins: { vcdiff: conditional_decoder }
    )
    channel = client.channels.get(channel_name)
    channel.on { |change| state_changes << change }
    subscribed = in_background { channel.subscribe { |msg| received_messages << msg } }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    subscribed.value

    # Establish base
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-1:0',
      channel_serial: 'serial-1',
      messages: [
        {
          id: 'msg-1:0',
          data: 'original base',
          encoding: nil
        }
      ]
    )

    await_condition('1 message received') { received_messages.length == 1 }

    # Send delta that will fail on first decode attempt
    # This triggers recovery → ATTACHING → ATTACHED
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-2:0',
      channel_serial: 'serial-2',
      messages: [
        {
          id: 'msg-2:0',
          data: 'bad-delta',
          encoding: 'vcdiff',
          extras: { delta: { from: 'msg-1:0', format: 'vcdiff' } }
        }
      ]
    )

    # Recovery: ATTACHING → server auto-responds with ATTACHED
    await_state(channel, :attached)

    state_changes.clear

    # After recovery, server resends from channelSerial with a fresh non-delta
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-3:0',
      channel_serial: 'serial-3',
      messages: [
        {
          id: 'msg-3:0',
          data: 'fresh after recovery',
          encoding: nil
        }
      ]
    )

    await_condition('2 messages received') { received_messages.length == 2 }

    # Channel recovered and is now attached
    expect(channel.state).to eq(:attached)

    # Messages received: the original base and the fresh message after recovery
    # (the failed delta msg-2 was discarded per RTL18b)
    expect(received_messages[0].data).to eq('original base')
    expect(received_messages[1].data).to eq('fresh after recovery')
    close_client(client)
  end

  # UTS: realtime/unit/RTL18/single-recovery-at-time-1
  it 'RTL18 - Only one recovery in progress at a time' do
    channel_name = "test-RTL18-single-recovery-#{random_id}"

    attach_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_messages << msg
          # Do NOT auto-respond with ATTACHED — leave recovery in progress
          if attach_messages.length == 1
            # Only respond to the initial attach
            mock_ws.send_to_client(action: :attached, channel: channel_name)
          end
        end
      end
    )

    failing_decoder = UTS::FailingMockVCDiffDecoder.new

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      plugins: { vcdiff: failing_decoder }
    )
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    initial_attach_count = attach_messages.length

    # Establish base
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-1:0',
      channel_serial: 'serial-1',
      messages: [
        {
          id: 'msg-1:0',
          data: 'base',
          encoding: nil
        }
      ]
    )

    # NOTE: the specification yields to the event loop (Future.delayed(Duration.zero)).
    process_pending_events

    # Send first delta that will fail — triggers recovery
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-2:0',
      messages: [
        {
          id: 'msg-2:0',
          data: 'bad-delta-1',
          encoding: 'vcdiff',
          extras: { delta: { from: 'msg-1:0', format: 'vcdiff' } }
        }
      ]
    )

    await_state(channel, :attaching)

    # Send second delta that also fails — recovery already in progress
    mock_ws.send_to_client(
      action: :message,
      channel: channel_name,
      id: 'msg-3:0',
      messages: [
        {
          id: 'msg-3:0',
          data: 'bad-delta-2',
          encoding: 'vcdiff',
          extras: { delta: { from: 'msg-2:0', format: 'vcdiff' } }
        }
      ]
    )

    # NOTE: the specification yields to the event loop (Future.delayed(Duration.zero)).
    process_pending_events

    # Only one recovery ATTACH was sent (not two)
    recovery_attaches = attach_messages.length - initial_attach_count
    expect(recovery_attaches).to eq(1)
    close_client(client)
  end
end
