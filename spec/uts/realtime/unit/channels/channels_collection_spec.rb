# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channels_collection.md in ably/specification.
#
# Spec points: RTS1, RTS2, RTS3a, RTS4c, RTS4d, RTS4e
#
# The specification gives most of these tests no mock, and some of them a client that
# connects automatically. Each of those clients is given a mock WebSocket with no
# handlers, whose connection attempts are never answered, so that no unit test reaches
# the network.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channels_collection' do
  # UTS: realtime/unit/RTS1/channels-collection-accessible-0
  it 'RTS1 - Channels collection accessible via RealtimeClient' do
    client = realtime_client(UTS::MockWebSocket.new, key: 'appId.keyId:keySecret')

    channels = client.channels

    expect(channels).to be_a(Ably::PubSub::Realtime::Channels)
    expect(channels).not_to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTS2/channel-exists-check-0
  it 'RTS2 - Check if channel exists' do
    channel_name = "test-RTS2-#{random_id}"

    client = realtime_client(UTS::MockWebSocket.new, key: 'appId.keyId:keySecret')

    # Before creating any channel
    exists_before = client.channels.exists?(channel_name)

    # Create the channel
    client.channels.get(channel_name)

    # After creating the channel
    exists_after = client.channels.exists?(channel_name)

    # Check for non-existent channel
    other_channel_name = "test-RTS2-other-#{random_id}"
    exists_other = client.channels.exists?(other_channel_name)

    expect(exists_before).to be(false)
    expect(exists_after).to be(true)
    expect(exists_other).to be(false)
    close_client(client)
  end

  # UTS: realtime/unit/RTS2/iterate-channels-1
  it 'RTS2 - Iterate through existing channels' do
    channel_name_a = "test-RTS2-a-#{random_id}"
    channel_name_b = "test-RTS2-b-#{random_id}"
    channel_name_c = "test-RTS2-c-#{random_id}"

    client = realtime_client(UTS::MockWebSocket.new, key: 'appId.keyId:keySecret')

    # Create several channels
    client.channels.get(channel_name_a)
    client.channels.get(channel_name_b)
    client.channels.get(channel_name_c)

    # Get all channel names
    names = client.channels.names

    expect(names).to include(channel_name_a)
    expect(names).to include(channel_name_b)
    expect(names).to include(channel_name_c)
    expect(names.length).to eq(3)
    close_client(client)
  end

  # UTS: realtime/unit/RTS3a/get-creates-new-channel-0
  it 'RTS3a - Get creates new channel if none exists' do
    channel_name = "test-RTS3a-#{random_id}"

    client = realtime_client(UTS::MockWebSocket.new, key: 'appId.keyId:keySecret')

    # Get a channel that doesn't exist yet
    channel = client.channels.get(channel_name)

    expect(channel).to be_a(Ably::PubSub::Realtime::Channel)
    expect(channel.name).to eq(channel_name)
    expect(client.channels.exists?(channel_name)).to be(true)
    close_client(client)
  end

  # UTS: realtime/unit/RTS3a/get-returns-existing-channel-1
  it 'RTS3a - Get returns existing channel' do
    channel_name = "test-RTS3a-existing-#{random_id}"

    client = realtime_client(UTS::MockWebSocket.new, key: 'appId.keyId:keySecret')

    # Get a channel
    channel1 = client.channels.get(channel_name)

    # Get the same channel again
    channel2 = client.channels.get(channel_name)

    expect(channel1).to be(channel2) # Same object reference
    expect(channel1.name).to eq(channel_name)
    expect(channel2.name).to eq(channel_name)
    close_client(client)
  end

  # UTS: realtime/unit/RTS3a/subscript-operator-channel-2
  it 'RTS3a - Operator subscript creates or returns channel' do
    channel_name = "test-RTS3a-subscript-#{random_id}"

    client = realtime_client(UTS::MockWebSocket.new, key: 'appId.keyId:keySecret')

    # Use subscript to get channel
    channel1 = client.channels[channel_name]

    # Use get() to get same channel
    channel2 = client.channels.get(channel_name)

    # Use subscript again
    channel3 = client.channels[channel_name]

    expect(channel1).to be(channel2)
    expect(channel2).to be(channel3)
    expect(channel1.name).to eq(channel_name)
    close_client(client)
  end

  # UTS: realtime/unit/RTS4c/release-nonexistent-noop-0
  it 'RTS4c - Release on non-existent channel is no-op' do
    channel_name = "test-RTS4c-nonexistent-#{random_id}"

    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)

    # Release a channel that was never created
    client.channels.release(channel_name)

    # Should complete without throwing
    expect(client.channels.exists?(channel_name)).to be(false)
    close_client(client)
  end

  # UTS: realtime/unit/RTS4d/release-removes-channel-0
  it 'RTS4d - Release removes an initialized channel' do
    channel_name = "test-RTS4d-#{random_id}"

    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)

    channel = client.channels.get(channel_name)
    expect(channel.state).to eq(:initialized)
    expect(client.channels.exists?(channel_name)).to be(true)

    client.channels.release(channel_name)

    expect(client.channels.exists?(channel_name)).to be(false)
    close_client(client)
  end

  # UTS: realtime/unit/RTS4d/release-after-detach-1
  it 'RTS4d - Release removes a channel once detached' do
    channel_name = "test-RTS4d-detached-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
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
    channel.detach
    expect(channel.state).to eq(:detached)

    client.channels.release(channel_name)

    expect(client.channels.exists?(channel_name)).to be(false)
    close_client(client)
  end

  # UTS: realtime/unit/RTS4e/release-attached-fails-0
  it 'RTS4e - Release of an attached channel fails' do
    channel_name = "test-RTS4e-attached-#{random_id}"

    captured_detach_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        captured_detach_messages << msg if msg.action == :detach
        mock_ws.send_to_client(action: :attached, channel: msg.channel) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)

    error = nil
    expect { client.channels.release(channel_name) }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(error.code).to eq(90_011)
    expect(error.status).to eq(400)
    expect(channel.state).to eq(:attached)
    expect(client.channels.exists?(channel_name)).to be(true)
    expect(client.channels.get(channel_name)).to be(channel)
    # NOTE: release is synchronous; processing pending events makes sure a DETACH it
    # wrongly queued would have reached the mock before the count is read.
    process_pending_events
    expect(captured_detach_messages.length).to eq(0)
    close_client(client)
  end

  # UTS: realtime/unit/RTS3a/get-after-release-new-3
  it 'RTS3a - Get after release creates new channel' do
    channel_name = "test-RTS3a-release-#{random_id}"

    client = realtime_client(UTS::MockWebSocket.new, key: 'appId.keyId:keySecret')

    # Create a channel
    channel1 = client.channels.get(channel_name)

    # Release it
    client.channels.release(channel_name)

    # Get the same channel name again
    channel2 = client.channels.get(channel_name)

    expect(channel1).not_to be(channel2) # Different object instances
    expect(channel2.name).to eq(channel_name)
    expect(client.channels.exists?(channel_name)).to be(true)
    close_client(client)
  end
end
