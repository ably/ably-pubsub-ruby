# frozen_string_literal: true

# Derived from uts/realtime/integration/channels/channel_subscribe_test.md in ably/specification.
#
# Spec points: RTL7, RTL7a, RTL7b, RTL7d

require 'uts/uts_helper'

# An AWAIT_STATE the specification leaves unbounded waits 15 s, the integration-testing.md
# bound for connection waits.
RSpec.describe 'UTS realtime/integration/channels/channel_subscribe' do
  let(:api_key) { sandbox.key_str }

  # UTS: realtime/integration/RTL7a/subscribe-all-messages-0
  it 'RTL7a - Subscribe with no name filter receives all messages' do
    channel_name = "subscribe-all-#{random_id}"

    publisher = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false)
    subscriber = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false)

    in_background { publisher.connect }
    in_background { subscriber.connect }
    await_state(publisher.connection, :connected, timeout: 15)
    await_state(subscriber.connection, :connected, timeout: 15)

    pub_channel = publisher.channels.get(channel_name)
    sub_channel = subscriber.channels.get(channel_name)

    received = []
    sub_channel.subscribe { |msg| received << msg }
    pub_channel.attach

    pub_channel.publish('event-a', 'data-a')
    pub_channel.publish('event-b', 'data-b')
    pub_channel.publish('event-c', 'data-c')

    poll_until('3 messages received', interval: 0.2, timeout: 10) { received.length >= 3 }

    expect(received.length).to eq(3)

    names = received.map(&:name)
    expect(names).to include('event-a')
    expect(names).to include('event-b')
    expect(names).to include('event-c')

    close_client(publisher)
    close_client(subscriber)
  end

  # UTS: realtime/integration/RTL7b/subscribe-filtered-by-name-0
  it 'RTL7b - Subscribe with name filter receives only matching messages' do
    channel_name = "subscribe-filtered-#{random_id}"

    publisher = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false)
    subscriber = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false)

    in_background { publisher.connect }
    in_background { subscriber.connect }
    await_state(publisher.connection, :connected, timeout: 15)
    await_state(subscriber.connection, :connected, timeout: 15)

    pub_channel = publisher.channels.get(channel_name)
    sub_channel = subscriber.channels.get(channel_name)

    # Subscribe only for "target" events
    target_received = []
    sub_channel.subscribe('target') { |msg| target_received << msg }

    # Also subscribe to all events to know when publishing is complete.
    # NOTE: the specification doesn't await this subscribe. The channel is already
    # attached, so the blocking call returns at once.
    all_received = []
    sub_channel.subscribe { |msg| all_received << msg }

    pub_channel.attach

    pub_channel.publish('other', 'ignored')
    pub_channel.publish('target', 'wanted-1')
    pub_channel.publish('other', 'ignored')
    pub_channel.publish('target', 'wanted-2')

    poll_until('4 messages received', interval: 0.2, timeout: 10) { all_received.length >= 4 }

    # All 4 messages arrived
    expect(all_received.length).to eq(4)

    # Filtered subscription received only "target" messages
    expect(target_received.length).to eq(2)
    expect(target_received[0].name).to eq('target')
    expect(target_received[0].data).to eq('wanted-1')
    expect(target_received[1].name).to eq('target')
    expect(target_received[1].data).to eq('wanted-2')

    close_client(publisher)
    close_client(subscriber)
  end

  # UTS: realtime/integration/RTL7/bidirectional-message-flow-0
  it 'RTL7 - Bidirectional message flow' do
    channel_name = "subscribe-bidir-#{random_id}"

    client_a = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false, client_id: 'client-a')
    client_b = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false, client_id: 'client-b')

    in_background { client_a.connect }
    in_background { client_b.connect }
    await_state(client_a.connection, :connected, timeout: 15)
    await_state(client_b.connection, :connected, timeout: 15)

    channel_a = client_a.channels.get(channel_name)
    channel_b = client_b.channels.get(channel_name)

    received_by_a = []
    received_by_b = []

    channel_a.subscribe { |msg| received_by_a << msg }
    channel_b.subscribe { |msg| received_by_b << msg }

    # A publishes, B should receive
    channel_a.publish('from-a', 'hello from a')

    # B publishes, A should receive
    channel_b.publish('from-b', 'hello from b')

    poll_until('both clients to receive 2 messages', interval: 0.2, timeout: 10) do
      received_by_a.length >= 2 && received_by_b.length >= 2
    end

    # Both clients receive messages from both publishers (including their own echoes)
    a_names = received_by_a.map(&:name)
    b_names = received_by_b.map(&:name)

    expect(a_names).to include('from-a')
    expect(a_names).to include('from-b')
    expect(b_names).to include('from-a')
    expect(b_names).to include('from-b')

    close_client(client_a)
    close_client(client_b)
  end
end
