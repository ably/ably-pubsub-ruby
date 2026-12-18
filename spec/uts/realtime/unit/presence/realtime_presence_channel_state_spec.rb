# frozen_string_literal: true

# Derived from uts/realtime/unit/presence/realtime_presence_channel_state.md in ably/specification.
#
# Spec points: RTL9, RTL9a, RTL11, RTL11a, RTP1, RTP5, RTP5a, RTP5b, RTP5f, RTP13

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/presence/realtime_presence_channel_state' do
  # TP2: a presence action as its number on the wire.
  def presence_action(name)
    %i[absent present enter leave update].index(name)
  end

  # A PresenceMessage as the server sends it, for a ProtocolMessage's +presence+ field.
  def wire_presence(action, **fields)
    { action: presence_action(action) }.merge(fields)
  end

  # UTS: realtime/unit/RTP1/has-presence-triggers-sync-0
  it 'RTP1 - HAS_PRESENCE flag triggers sync' do
    channel_name = "test-RTP1-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
          # Server follows up with SYNC
          mock_ws.send_to_client(
            action: :sync,
            channel: channel_name,
            channel_serial: 'seq1:',
            presence: [
              wire_presence(:present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100)
            ]
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Wait for sync to complete
    members = channel.presence.get

    expect(members.length).to eq(1)
    expect(members[0].client_id).to eq('alice')
    expect(channel.presence.sync_complete?).to be(true)

    close_client(client)
  end

  # UTS: realtime/unit/RTP1/no-has-presence-empty-1
  it 'RTP1 - No HAS_PRESENCE flag means empty presence' do
    channel_name = "test-RTP1-empty-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # No HAS_PRESENCE flag
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    members = channel.presence.get

    expect(members.length).to eq(0)
    expect(channel.presence.sync_complete?).to be(true) # Immediately in sync

    close_client(client)
  end

  # UTS: realtime/unit/RTP1/no-has-presence-clears-existing-2
  it 'RTP1, RTP19a - No HAS_PRESENCE clears existing members' do
    channel_name = "test-RTP19a-#{random_id}"

    connection_count = 0
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        conn.respond_with_success(action: :connected, connection_id: "conn-#{connection_count}")
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          if connection_count == 1
            # First attach: has presence
            mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
            mock_ws.send_to_client(
              action: :sync,
              channel: channel_name,
              channel_serial: 'seq1:',
              presence: [
                wire_presence(:present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100),
                wire_presence(:present, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100)
              ]
            )
          else
            # Second attach: no HAS_PRESENCE
            mock_ws.send_to_client(action: :attached, channel: channel_name)
          end
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Verify members exist after first sync
    members = channel.presence.get
    expect(members.length).to eq(2)

    # Track LEAVE events
    leave_events = []
    channel.presence.subscribe(:leave) { |event| leave_events << event }

    # Simulate disconnect and reconnect
    connection_changes = record_state_changes(client.connection)
    mock_ws.active_connection.simulate_disconnect
    # NOTE: AWAIT_STATE DISCONNECTED in the specification. The client reconnects at once
    # (RTN15a), so this waits for the change to DISCONNECTED rather than for the state.
    await_state_change(connection_changes, :disconnected)

    # Reconnect — this time ATTACHED without HAS_PRESENCE
    await_state(client.connection, :connected)
    await_state(channel, :attached)

    members_after = channel.presence.get
    process_pending_events

    # All members removed
    expect(members_after.length).to eq(0)

    # LEAVE events emitted for each member
    expect(leave_events.length).to eq(2)
    expect(leave_events.map(&:client_id)).to include('alice')
    expect(leave_events.map(&:client_id)).to include('bob')

    # LEAVE events have id=null per RTP19a
    expect(leave_events).to all(have_attributes(id: nil))

    close_client(client)
  end

  # UTS: realtime/unit/RTP5a/detached-clears-presence-maps-0
  it 'RTP5a - DETACHED clears both presence maps' do
    channel_name = "test-RTP5a-detached-#{random_id}"

    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
          if attach_count == 1
            mock_ws.send_to_client(
              action: :sync,
              channel: channel_name,
              channel_serial: 'seq1:',
              presence: [
                wire_presence(:present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100)
              ]
            )
          end
          # The re-attach made by presence.get below gets no SYNC
        elsif msg.action == :detach
          mock_ws.send_to_client(action: :detached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Verify member exists
    members = channel.presence.get
    expect(members.length).to eq(1)

    # Track events — LEAVE should NOT be emitted on clear
    leave_events = []
    channel.presence.subscribe(:leave) { |event| leave_events << event }

    # Detach the channel
    channel.detach
    expect(channel.state).to eq(:detached)
    process_pending_events

    # RTP5a: No LEAVE events emitted when clearing on DETACHED
    expect(leave_events.length).to eq(0)

    # Presence map is cleared. get() re-attaches the channel (RTP11e), and the
    # mock sends no SYNC for that attach, so this reads the map DETACHED left.
    members_after = channel.presence.get(wait_for_sync: false)
    expect(members_after.length).to eq(0)

    close_client(client)
  end

  # UTS: realtime/unit/RTP5a/failed-clears-presence-maps-1
  it 'RTP5a - FAILED clears both presence maps' do
    channel_name = "test-RTP5a-failed-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
          mock_ws.send_to_client(
            action: :sync,
            channel: channel_name,
            channel_serial: 'seq1:',
            presence: [
              wire_presence(:present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100)
            ]
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    members = channel.presence.get
    expect(members.length).to eq(1)

    leave_events = []
    channel.presence.subscribe(:leave) { |event| leave_events << event }

    # Server sends channel ERROR to put channel in FAILED state
    mock_ws.send_to_client(
      action: :error,
      channel: channel_name,
      error: { code: 90_001, message: 'Channel failed' }
    )

    await_state(channel, :failed)

    # RTP5a: No LEAVE events emitted
    expect(leave_events.length).to eq(0)

    close_client(client)
  end

  # UTS: realtime/unit/RTP5b/attached-sends-queued-presence-0
  it 'RTP5b - ATTACHED sends queued presence messages' do
    channel_name = "test-RTP5b-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Delay attach response
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach — channel goes to ATTACHING
    in_background { channel.attach }
    await_state(channel, :attaching)
    await_condition('the ATTACH message') { mock_ws.messages_from_client.any? { |m| m.action == :attach } }

    # Queue presence while channel is ATTACHING
    enter_future = in_background { channel.presence.enter('queued') }
    await_blocked(enter_future)

    # No presence sent yet
    expect(captured_presence.length).to eq(0)

    # Complete the attach
    mock_ws.send_to_client(action: :attached, channel: channel_name)

    enter_future.value

    # Queued presence was sent after attach completed
    expect(captured_presence.length).to eq(1)
    expect(captured_presence[0].presence[0].action).to eq(presence_action(:enter))
    expect(captured_presence[0].presence[0].data).to eq('queued')

    close_client(client)
  end

  # UTS: realtime/unit/RTP5f/suspended-maintains-presence-map-0
  it 'RTP5f - SUSPENDED maintains presence map' do
    channel_name = "test-RTP5f-#{random_id}"

    enable_fake_timers

    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        if connection_attempt_count == 1
          conn.respond_with_success(
            action: :connected,
            connection_id: 'connection-id',
            connection_details: {
              connection_key: 'connection-key',
              max_idle_interval: 15_000,
              connection_state_ttl: 5000
            }
          )
        else
          # Refuse all reconnection attempts so the connection enters SUSPENDED
          conn.respond_with_refused
        end
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
          mock_ws.send_to_client(
            action: :sync,
            channel: channel_name,
            channel_serial: 'seq1:',
            presence: [
              wire_presence(:present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100),
              wire_presence(:present, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100)
            ]
          )
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'fake.key:secret',
      auto_connect: false,
      disconnected_retry_timeout: 1
    )
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    members = channel.presence.get
    expect(members.length).to eq(2)

    # Channel becomes SUSPENDED when the connection transitions to SUSPENDED (RTL3c)
    mock_ws.active_connection.simulate_disconnect

    # Advance time past connectionStateTtl until the connection enters SUSPENDED
    15.times do
      advance_time(2000)
      break if client.connection.state == :suspended
    end

    await_state(client.connection, :suspended)
    await_state(channel, :suspended)

    # PresenceMap is maintained during SUSPENDED
    members_during_suspended = channel.presence.get(wait_for_sync: false)

    # Members still exist in the map
    expect(members_during_suspended.length).to eq(2)

    close_client(client)
  end

  # UTS: realtime/unit/RTP13/sync-complete-attribute-0
  it 'RTP13 - syncComplete attribute' do
    channel_name = "test-RTP13-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
          # Start multi-message SYNC (cursor is non-empty)
          mock_ws.send_to_client(
            action: :sync,
            channel: channel_name,
            channel_serial: 'seq1:cursor1',
            presence: [
              wire_presence(:present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100)
            ]
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Sync is in progress — not yet complete
    expect(channel.presence.sync_complete?).to be(false)

    # Complete the sync (empty cursor)
    mock_ws.send_to_client(
      action: :sync,
      channel: channel_name,
      channel_serial: 'seq1:',
      presence: [
        wire_presence(:present, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100)
      ]
    )
    process_pending_events

    expect(channel.presence.sync_complete?).to be(true)

    close_client(client)
  end

  # UTS: realtime/unit/RTL9/presence-attribute-0
  it 'RTL9, RTL9a - RealtimeChannel#presence attribute' do
    channel_name = "test-RTL9a-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: ->(_msg) {}
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    presence = channel.presence

    expect(presence).to be_a(Ably::PubSub::Realtime::Presence)
    expect(presence).not_to be_nil

    # RTL9a - Same presence object returned for same channel
    expect(channel.presence).to equal(channel.presence) # identity check — same instance

    close_client(client)
  end

  # UTS: realtime/unit/RTL11/queued-presence-fail-detached-0
  it 'RTL11 - Queued presence actions fail on DETACHED' do
    channel_name = "test-RTL11-detached-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :detach
          mock_ws.send_to_client(action: :detached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Attach then detach to put channel in DETACHED state
    channel.attach
    channel.detach
    expect(channel.state).to eq(:detached)

    # Attempting presence on a DETACHED channel should error immediately
    error = nil
    expect { channel.presence.enter('queued-enter') }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    # No presence messages were sent
    expect(captured_presence.length).to eq(0)

    # The enter completed with an error
    expect(error).to be_a(Ably::Exceptions::BaseAblyException)
    expect(error.code).not_to be_nil

    close_client(client)
  end

  # UTS: realtime/unit/RTL11/queued-presence-fail-suspended-1
  it 'RTL11 - Queued presence actions fail on SUSPENDED' do
    channel_name = "test-RTL11-suspended-#{random_id}"

    enable_fake_timers

    connection_attempt_count = 0
    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        if connection_attempt_count == 1
          conn.respond_with_success(
            action: :connected,
            connection_id: 'connection-id',
            connection_details: {
              connection_key: 'connection-key',
              max_idle_interval: 15_000,
              connection_state_ttl: 5000
            }
          )
        else
          # Refuse all reconnection attempts so the connection enters SUSPENDED
          conn.respond_with_refused
        end
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Do NOT respond — leave channel in ATTACHING
        elsif msg.action == :presence
          captured_presence << msg
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'fake.key:secret',
      client_id: 'my-client',
      auto_connect: false,
      disconnected_retry_timeout: 1
    )
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    in_background { channel.attach }
    await_state(channel, :attaching)
    await_condition('the ATTACH message') { mock_ws.messages_from_client.any? { |m| m.action == :attach } }

    # Queue multiple presence actions
    enter_future = in_background { channel.presence.enter('queued-enter') }
    update_future = in_background { channel.presence.update('queued-update') }
    await_blocked(enter_future)
    await_blocked(update_future)

    expect(captured_presence.length).to eq(0)

    # Connection goes SUSPENDED, causing channel to go SUSPENDED (RTL3c)
    mock_ws.active_connection.simulate_disconnect

    # Advance time past connectionStateTtl until the connection enters SUSPENDED
    15.times do
      advance_time(2000)
      break if client.connection.state == :suspended
    end

    await_state(client.connection, :suspended)
    await_state(channel, :suspended)

    # No presence messages were sent
    expect(captured_presence.length).to eq(0)

    # Both queued futures completed with errors
    expect { enter_future.value }.to raise_error(Ably::Exceptions::BaseAblyException)

    expect { update_future.value }.to raise_error(Ably::Exceptions::BaseAblyException)

    close_client(client)
  end

  # UTS: realtime/unit/RTL11/queued-presence-fail-failed-2
  it 'RTL11 - Queued presence actions fail on FAILED' do
    channel_name = "test-RTL11-failed-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Do NOT respond — leave channel in ATTACHING
        elsif msg.action == :presence
          captured_presence << msg
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    in_background { channel.attach }
    await_state(channel, :attaching)
    await_condition('the ATTACH message') { mock_ws.messages_from_client.any? { |m| m.action == :attach } }

    # Queue presence
    enter_future = in_background { channel.presence.enter('queued-enter') }
    await_blocked(enter_future)

    expect(captured_presence.length).to eq(0)

    # Server sends ERROR for this channel — channel goes FAILED
    mock_ws.send_to_client(
      action: :error,
      channel: channel_name,
      error: { code: 90_001, message: 'Channel failed' }
    )

    await_state(channel, :failed)

    # No presence messages were sent
    expect(captured_presence.length).to eq(0)

    # Queued future completed with an error
    expect { enter_future.value }.to raise_error(Ably::Exceptions::BaseAblyException)

    close_client(client)
  end

  # UTS: realtime/unit/RTL11a/ack-nack-unaffected-by-state-0
  it 'RTL11a - ACK/NACK unaffected by channel state changes' do
    channel_name = "test-RTL11a-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          # Do NOT send ACK yet — hold it
        elsif msg.action == :detach
          mock_ws.send_to_client(action: :detached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Send presence — it goes to the server, but no ACK yet
    enter_future = in_background { channel.presence.enter('awaiting-ack') }
    await_condition('the PRESENCE message') { captured_presence.length == 1 }
    expect(captured_presence.length).to eq(1)

    # Detach the channel
    in_background { channel.detach }
    await_state(channel, :detached)

    # Now the server sends the ACK for the presence message that was already sent
    mock_ws.send_to_client(
      action: :ack,
      msg_serial: captured_presence[0].msg_serial,
      count: 1
    )

    # The enter future resolves successfully — ACK was processed despite channel being DETACHED
    expect { enter_future.value }.not_to raise_error # should complete without error

    close_client(client)
  end
end
