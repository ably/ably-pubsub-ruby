# frozen_string_literal: true

# Derived from uts/realtime/integration/channels/channel_publish_test.md in ably/specification.
#
# Spec points: RTL6, RTL6f, RSL4, RSL6, RSL6a2, RTN7a

require 'uts/uts_helper'

# An AWAIT_STATE the specification leaves unbounded waits 15 s, the integration-testing.md
# bound for connection waits.
RSpec.describe 'UTS realtime/integration/channels/channel_publish' do
  let(:api_key) { sandbox.key_str }

  # Key at index 3 has subscribe-only capability: {"*":["subscribe"]}
  let(:subscribe_only_key) { sandbox.key(3).key_str }

  with_protocol_variants do
    # UTS: realtime/integration/RTL6/string-data-roundtrip-0
    it 'RTL6, RSL4d2 - String data round-trip' do
      channel_name = "publish-string-#{random_id}"

      publisher = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: use_binary_protocol)
      subscriber = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: use_binary_protocol)

      in_background { publisher.connect }
      in_background { subscriber.connect }
      await_state(publisher.connection, :connected, timeout: 15)
      await_state(subscriber.connection, :connected, timeout: 15)

      pub_channel = publisher.channels.get(channel_name)
      sub_channel = subscriber.channels.get(channel_name)

      # Subscribe first, then publish
      received = []
      sub_channel.subscribe { |msg| received << msg }
      pub_channel.attach

      pub_channel.publish('string-event', 'hello world')

      poll_until('1 message received', interval: 0.2, timeout: 10) { received.length >= 1 }

      expect(received.length).to eq(1)
      expect(received[0].name).to eq('string-event')
      expect(received[0].data).to eq('hello world')
      expect(received[0].data).to be_a(String)

      close_client(publisher)
      close_client(subscriber)
    end

    # UTS: realtime/integration/RTL6/json-data-roundtrip-1
    it 'RTL6, RSL4d3 - JSON object data round-trip' do
      channel_name = "publish-json-#{random_id}"

      publisher = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: use_binary_protocol)
      subscriber = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: use_binary_protocol)

      in_background { publisher.connect }
      in_background { subscriber.connect }
      await_state(publisher.connection, :connected, timeout: 15)
      await_state(subscriber.connection, :connected, timeout: 15)

      pub_channel = publisher.channels.get(channel_name)
      sub_channel = subscriber.channels.get(channel_name)

      json_data = { 'key' => 'value', 'nested' => { 'count' => 42 }, 'list' => [1, 2, 3] }

      received = []
      sub_channel.subscribe { |msg| received << msg }
      pub_channel.attach

      pub_channel.publish('json-event', json_data)

      poll_until('1 message received', interval: 0.2, timeout: 10) { received.length >= 1 }

      expect(received.length).to eq(1)
      expect(received[0].name).to eq('json-event')
      expect(received[0].data['key']).to eq('value')
      expect(received[0].data['nested']['count']).to eq(42)
      expect(received[0].data['list']).to eq([1, 2, 3])

      close_client(publisher)
      close_client(subscriber)
    end

    # UTS: realtime/integration/RTL6/binary-data-roundtrip-2
    it 'RTL6, RSL4d1 - Binary data round-trip' do
      channel_name = "publish-binary-#{random_id}"

      publisher = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: use_binary_protocol)
      subscriber = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: use_binary_protocol)

      in_background { publisher.connect }
      in_background { subscriber.connect }
      await_state(publisher.connection, :connected, timeout: 15)
      await_state(subscriber.connection, :connected, timeout: 15)

      pub_channel = publisher.channels.get(channel_name)
      sub_channel = subscriber.channels.get(channel_name)

      # A binary payload with known content: binary data in Ruby is an ASCII-8BIT String
      binary_data = [0, 1, 2, 255, 128, 64].pack('C*')

      received = []
      sub_channel.subscribe { |msg| received << msg }
      pub_channel.attach

      pub_channel.publish('binary-event', binary_data)

      poll_until('1 message received', interval: 0.2, timeout: 10) { received.length >= 1 }

      expect(received.length).to eq(1)
      expect(received[0].name).to eq('binary-event')
      expect(received[0].data.encoding).to eq(Encoding::ASCII_8BIT)
      expect(received[0].data).to eq(binary_data)

      close_client(publisher)
      close_client(subscriber)
    end

    # UTS: realtime/integration/RTL6f/connectionid-matches-publisher-0
    it 'RTL6f - connectionId matches publisher' do
      channel_name = "publish-connid-#{random_id}"

      publisher = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: use_binary_protocol)
      subscriber = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: use_binary_protocol)

      in_background { publisher.connect }
      in_background { subscriber.connect }
      await_state(publisher.connection, :connected, timeout: 15)
      await_state(subscriber.connection, :connected, timeout: 15)

      pub_channel = publisher.channels.get(channel_name)
      sub_channel = subscriber.channels.get(channel_name)

      publisher_connection_id = publisher.connection.id

      received = []
      sub_channel.subscribe { |msg| received << msg }
      pub_channel.attach

      pub_channel.publish('connid-test', 'data')

      poll_until('1 message received', interval: 0.2, timeout: 10) { received.length >= 1 }

      expect(received[0].connection_id).to eq(publisher_connection_id)
      expect(received[0].connection_id).not_to eq(subscriber.connection.id)

      close_client(publisher)
      close_client(subscriber)
    end

    # UTS: realtime/integration/RSL6a2/message-extras-roundtrip-0
    it 'RSL6a2 - Message extras round-trip' do
      channel_name = "pushenabled:publish-extras-#{random_id}"

      publisher = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: use_binary_protocol)
      subscriber = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: use_binary_protocol)

      in_background { publisher.connect }
      in_background { subscriber.connect }
      await_state(publisher.connection, :connected, timeout: 15)
      await_state(subscriber.connection, :connected, timeout: 15)

      pub_channel = publisher.channels.get(channel_name)
      sub_channel = subscriber.channels.get(channel_name)

      extras = { 'push' => { 'notification' => { 'title' => 'Testing' } } }

      received = []
      sub_channel.subscribe { |msg| received << msg }
      pub_channel.attach

      pub_channel.publish(Ably::Models::Message(name: 'extras-test', data: 'payload', extras: extras))

      poll_until('1 message received', interval: 0.2, timeout: 10) { received.length >= 1 }

      expect(received[0].extras).not_to be_nil
      expect(received[0].extras['push']['notification']['title']).to eq('Testing')

      close_client(publisher)
      close_client(subscriber)
    end

    # UTS: realtime/integration/RTN7a/publish-without-capability-nacked-0
    it 'RTN7a - Publish without capability is refused with a NACK' do
      channel_name = "publish-not-allowed-#{random_id}"

      # Use key with subscribe-only capability
      client = sandbox_realtime_client(subscribe_only_key, auto_connect: false, use_binary_protocol: use_binary_protocol)

      in_background { client.connect }
      await_state(client.connection, :connected, timeout: 15)

      channel = client.channels.get(channel_name)

      # Attach succeeds (subscribe-only key can attach to any channel)
      channel.attach
      expect(channel.state).to eq(:attached)

      # Publish should fail: the key lacks publish capability
      expect { channel.publish('test', 'data') }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
        expect(error.code).to eq(40160)
        expect(error.status).to eq(401)
      }

      # A NACK fails only the message: the channel stays ATTACHED
      expect(channel.state).to eq(:attached)
      expect(channel.error_reason).to be_nil

      # Connection should remain connected
      expect(client.connection.state).to eq(:connected)

      close_client(client)
    end
  end
end
