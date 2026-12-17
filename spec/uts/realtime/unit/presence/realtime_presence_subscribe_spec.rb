# frozen_string_literal: true

# Derived from uts/realtime/unit/presence/realtime_presence_subscribe.md in ably/specification.
#
# Spec points: RTP6, RTP6a, RTP6b, RTP6d, RTP6e, RTP7, RTP7a, RTP7b, RTP7c
#
# presence.subscribe blocks until the channel is attached unless attach_on_subscribe is
# false. Every mock here answers ATTACH at once, so subscribe is called directly. Listeners
# run on the dispatch thread, so what they record is read after process_pending_events.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/presence/realtime_presence_subscribe' do
  # TP2: a presence action as its number on the wire.
  def presence_action(name)
    %i[absent present enter leave update].index(name)
  end

  # A PresenceMessage as the server sends it, for a ProtocolMessage's +presence+ field.
  def wire_presence(action, **fields)
    { action: presence_action(action) }.merge(fields)
  end

  # UTS: realtime/unit/RTP6a/subscribe-all-presence-events-0
  it 'RTP6a - Subscribe to all presence events' do
    channel_name = "test-RTP6a-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    received_events = []
    channel.presence.subscribe { |event| received_events << event }

    await_state(channel, :attached)

    # Server delivers ENTER, UPDATE, and LEAVE events
    mock_ws.send_to_client(
      action: :presence,
      channel: channel_name,
      presence: [
        wire_presence(:enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 1000)
      ]
    )

    mock_ws.send_to_client(
      action: :presence,
      channel: channel_name,
      presence: [
        wire_presence(:update, client_id: 'alice', connection_id: 'c1', id: 'c1:1:0', timestamp: 2000, data: 'updated')
      ]
    )

    mock_ws.send_to_client(
      action: :presence,
      channel: channel_name,
      presence: [
        wire_presence(:leave, client_id: 'alice', connection_id: 'c1', id: 'c1:2:0', timestamp: 3000)
      ]
    )
    process_pending_events

    expect(received_events.length).to eq(3)
    expect(received_events[0].action).to eq(:enter)
    expect(received_events[0].client_id).to eq('alice')
    expect(received_events[1].action).to eq(:update)
    expect(received_events[1].data).to eq('updated')
    expect(received_events[2].action).to eq(:leave)

    close_client(client)
  end

  # UTS: realtime/unit/RTP6b/subscribe-filtered-by-action-0
  it 'RTP6b - Subscribe filtered by action' do
    channel_name = "test-RTP6b-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    enter_events = []
    leave_events = []

    channel.presence.subscribe(:enter) { |event| enter_events << event }

    channel.presence.subscribe(:leave) { |event| leave_events << event }

    # Server delivers all three action types
    mock_ws.send_to_client(
      action: :presence,
      channel: channel_name,
      presence: [
        wire_presence(:enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 1000),
        wire_presence(:update, client_id: 'alice', connection_id: 'c1', id: 'c1:1:0', timestamp: 2000),
        wire_presence(:leave, client_id: 'alice', connection_id: 'c1', id: 'c1:2:0', timestamp: 3000)
      ]
    )
    process_pending_events

    # ENTER listener only gets ENTER events
    expect(enter_events.length).to eq(1)
    expect(enter_events[0].action).to eq(:enter)

    # LEAVE listener only gets LEAVE events
    expect(leave_events.length).to eq(1)
    expect(leave_events[0].action).to eq(:leave)

    # Neither listener receives UPDATE

    close_client(client)
  end

  # UTS: realtime/unit/RTP6b/subscribe-filtered-multiple-actions-1
  it 'RTP6b - Subscribe filtered by multiple actions' do
    channel_name = "test-RTP6b-multi-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    enter_leave_events = []
    channel.presence.subscribe(:enter, :leave) { |event| enter_leave_events << event }

    mock_ws.send_to_client(
      action: :presence,
      channel: channel_name,
      presence: [
        wire_presence(:enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 1000),
        wire_presence(:update, client_id: 'alice', connection_id: 'c1', id: 'c1:1:0', timestamp: 2000),
        wire_presence(:leave, client_id: 'alice', connection_id: 'c1', id: 'c1:2:0', timestamp: 3000)
      ]
    )
    process_pending_events

    # Only ENTER and LEAVE events received — UPDATE filtered out
    expect(enter_leave_events.length).to eq(2)
    expect(enter_leave_events[0].action).to eq(:enter)
    expect(enter_leave_events[1].action).to eq(:leave)

    close_client(client)
  end

  # UTS: realtime/unit/RTP6d/subscribe-implicitly-attaches-0
  it 'RTP6d - Subscribe implicitly attaches channel' do
    channel_name = "test-RTP6d-#{random_id}"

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

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(channel.state).to eq(:initialized)

    # Subscribe without explicitly attaching — should trigger implicit attach
    channel.presence.subscribe { |_event| nil }

    await_state(channel, :attached)

    expect(attach_count).to eq(1)
    expect(channel.state).to eq(:attached)

    close_client(client)
  end

  # UTS: realtime/unit/RTP6e/subscribe-no-attach-option-0
  it 'RTP6e - Subscribe with attachOnSubscribe=false does not attach' do
    channel_name = "test-RTP6e-#{random_id}"

    attach_count = 0
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        attach_count += 1 if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(channel.state).to eq(:initialized)

    channel.presence.subscribe { |_event| nil }
    process_pending_events

    # Channel stays in INITIALIZED — no implicit attach
    expect(channel.state).to eq(:initialized)
    expect(attach_count).to eq(0)

    close_client(client)
  end

  # UTS: realtime/unit/RTP7c/unsubscribe-all-listeners-0
  it 'RTP7c - Unsubscribe all listeners' do
    channel_name = "test-RTP7c-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    events_a = []
    events_b = []

    channel.presence.subscribe { |event| events_a << event }
    channel.presence.subscribe { |event| events_b << event }

    # Deliver first event — both listeners receive it
    mock_ws.send_to_client(
      action: :presence,
      channel: channel_name,
      presence: [
        wire_presence(:enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 1000)
      ]
    )
    process_pending_events

    expect(events_a.length).to eq(1)
    expect(events_b.length).to eq(1)

    # Unsubscribe all
    channel.presence.unsubscribe

    # Deliver second event — no listeners receive it
    mock_ws.send_to_client(
      action: :presence,
      channel: channel_name,
      presence: [
        wire_presence(:enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 2000)
      ]
    )
    process_pending_events

    expect(events_a.length).to eq(1) # No new events after unsubscribe
    expect(events_b.length).to eq(1)

    close_client(client)
  end

  # UTS: realtime/unit/RTP7a/unsubscribe-specific-listener-0
  it 'RTP7a - Unsubscribe specific listener' do
    channel_name = "test-RTP7a-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    events_a = []
    events_b = []

    listener_a = ->(event) { events_a << event }
    listener_b = ->(event) { events_b << event }

    channel.presence.subscribe(&listener_a)
    channel.presence.subscribe(&listener_b)

    # Unsubscribe only listener_a
    channel.presence.unsubscribe(&listener_a)

    mock_ws.send_to_client(
      action: :presence,
      channel: channel_name,
      presence: [
        wire_presence(:enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 1000)
      ]
    )
    process_pending_events

    expect(events_a.length).to eq(0) # Unsubscribed — no events
    expect(events_b.length).to eq(1) # Still subscribed — receives event

    close_client(client)
  end

  # UTS: realtime/unit/RTP7b/unsubscribe-for-specific-action-0
  it 'RTP7b - Unsubscribe listener for specific action' do
    channel_name = "test-RTP7b-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    received = []
    listener = ->(event) { received << event }

    # Subscribe to both ENTER and LEAVE
    channel.presence.subscribe(:enter, &listener)
    channel.presence.subscribe(:leave, &listener)

    # Unsubscribe only for ENTER
    channel.presence.unsubscribe(:enter, &listener)

    mock_ws.send_to_client(
      action: :presence,
      channel: channel_name,
      presence: [
        wire_presence(:enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 1000),
        wire_presence(:leave, client_id: 'alice', connection_id: 'c1', id: 'c1:1:0', timestamp: 2000)
      ]
    )
    process_pending_events

    # Only LEAVE received — ENTER subscription was removed
    expect(received.length).to eq(1)
    expect(received[0].action).to eq(:leave)

    close_client(client)
  end

  # UTS: realtime/unit/RTP6/presence-events-update-map-0
  it 'RTP6 - Presence events update the PresenceMap' do
    channel_name = "test-RTP6-map-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.subscribe { |_event| nil }

    # Server delivers ENTER
    mock_ws.send_to_client(
      action: :presence,
      channel: channel_name,
      presence: [
        wire_presence(:enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 1000, data: 'hello')
      ]
    )
    process_pending_events

    members = channel.presence.get(wait_for_sync: false)

    expect(members.length).to eq(1)
    expect(members[0].client_id).to eq('alice')
    expect(members[0].data).to eq('hello')
    expect(members[0].action).to eq(:present) # Stored as PRESENT per RTP2d2

    close_client(client)
  end

  # UTS: realtime/unit/RTP6/multiple-presence-in-single-message-1
  it 'RTP6 - Multiple presence messages in single ProtocolMessage' do
    channel_name = "test-RTP6-batch-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    received = []
    channel.presence.subscribe { |event| received << event }

    # Server delivers multiple presence events in one ProtocolMessage
    mock_ws.send_to_client(
      action: :presence,
      channel: channel_name,
      presence: [
        wire_presence(:enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 1000),
        wire_presence(:enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 1000),
        wire_presence(:enter, client_id: 'carol', connection_id: 'c3', id: 'c3:0:0', timestamp: 1000)
      ]
    )
    process_pending_events

    expect(received.length).to eq(3)
    expect(received[0].client_id).to eq('alice')
    expect(received[1].client_id).to eq('bob')
    expect(received[2].client_id).to eq('carol')

    close_client(client)
  end
end
