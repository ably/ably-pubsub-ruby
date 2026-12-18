# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_additional_attached.md in ably/specification.
#
# Spec points: RTL12
#
# Listeners run on the client's dispatch thread. Each test lets the callbacks for an
# attach run (process_pending_events) before it starts recording, and before it reads
# what a listener recorded.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_additional_attached' do
  # UTS: realtime/unit/RTL12/update-emits-with-error-0
  it 'RTL12 - Additional ATTACHED with resumed=false emits UPDATE with error' do
    channel_name = "test-RTL12-update-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    process_pending_events

    update_events = []
    channel.on(:update) { |change| update_events << change }

    # Server sends additional ATTACHED without RESUMED flag, with an error
    # (e.g., loss of message continuity after transport resume)
    mock_ws.send_to_client(
      action: :attached,
      channel: channel_name,
      error: { code: 50_000, status_code: 500, message: 'generic serverside failure' }
    )

    process_pending_events

    expect(channel.state).to eq(:attached)
    expect(update_events.length).to eq(1)
    expect(update_events[0].event).to eq(:update)
    expect(update_events[0].current).to eq(:attached)
    expect(update_events[0].previous).to eq(:attached)
    expect(update_events[0].resumed).to be(false)
    expect(update_events[0].reason.code).to eq(50_000)
    close_client(client)
  end

  # UTS: realtime/unit/RTL12/resumed-no-update-1
  it 'RTL12 - Additional ATTACHED with resumed=true does NOT emit UPDATE' do
    channel_name = "test-RTL12-no-update-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    process_pending_events

    update_events = []
    channel.on(:update) { |change| update_events << change }

    # Server sends additional ATTACHED WITH RESUMED flag
    # This indicates successful resume with no loss of continuity
    mock_ws.send_to_client(
      action: :attached,
      channel: channel_name,
      flags: 4 # RESUMED (TR3c)
    )

    process_pending_events

    expect(channel.state).to eq(:attached)
    expect(update_events.length).to eq(0)
    close_client(client)
  end

  # UTS: realtime/unit/RTL12/no-error-null-reason-2
  it 'RTL12 - Additional ATTACHED without error has null reason' do
    channel_name = "test-RTL12-no-error-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    process_pending_events

    update_events = []
    channel.on(:update) { |change| update_events << change }

    # Server sends additional ATTACHED without RESUMED flag and without error
    mock_ws.send_to_client(action: :attached, channel: channel_name)

    process_pending_events

    expect(channel.state).to eq(:attached)
    expect(update_events.length).to eq(1)
    expect(update_events[0].resumed).to be(false)
    expect(update_events[0].reason).to be_nil
    close_client(client)
  end
end
