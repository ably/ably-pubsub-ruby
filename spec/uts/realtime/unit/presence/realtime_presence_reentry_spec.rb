# frozen_string_literal: true

# Derived from uts/realtime/unit/presence/realtime_presence_reentry.md in ably/specification.
#
# Spec points: RTP17a, RTP17e, RTP17g, RTP17g1, RTP17i
#
# The mock echoes each PRESENCE back to the client, as the server does, since the RTP17
# internal presence map is filled from those echoes, not from enter() itself.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/presence/realtime_presence_reentry' do
  # TP2: a presence action as its number on the wire.
  def presence_action(name)
    %i[absent present enter leave update].index(name)
  end

  # A PresenceMessage as the server sends it, for a ProtocolMessage's +presence+ field.
  def wire_presence(action, **fields)
    { action: presence_action(action) }.merge(fields)
  end

  # UTS: realtime/unit/RTP17i/auto-reentry-on-attached-0
  it 'RTP17i - Automatic re-entry on ATTACHED (non-RESUMED)' do
    channel_name = "test-RTP17i-#{random_id}"

    connection_count = 0
    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        conn.respond_with_success(action: :connected, connection_id: "conn-#{connection_count}")
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
          # Server echoes the presence event back to the client.
          # This populates the LocalPresenceMap (RTP17) which is keyed by
          # server echoes, not by the client's own enter() calls.
          msg.presence.each_with_index do |p, idx|
            mock_ws.send_to_client(
              action: :presence,
              channel: channel_name,
              connection_id: "conn-#{connection_count}",
              presence: [
                {
                  action: p.action,
                  client_id: p.client_id || 'my-client',
                  connection_id: "conn-#{connection_count}",
                  id: "conn-#{connection_count}:#{msg.msg_serial}:#{idx}",
                  timestamp: now_ms,
                  data: p.data
                }
              ]
            )
          end
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Enter presence
    channel.presence.enter('hello')

    expect(captured_presence.length).to eq(1)

    # Clear captured to track only re-entry messages
    # NOTE: the specification clears this after DISCONNECTED. The mock accepts the
    # reconnection at once, so the re-entry may be sent before the test sees DISCONNECTED;
    # clearing it just before the drop records the same messages.
    captured_presence = []

    # Simulate disconnect and reconnect (new connectionId)
    connection_changes = record_state_changes(client.connection)
    mock_ws.active_connection.simulate_disconnect
    # NOTE: AWAIT_STATE DISCONNECTED in the specification; see await_state_change.
    await_state_change(connection_changes, :disconnected)

    # Reconnect — triggers reattach with new ATTACHED (non-RESUMED)
    await_state(client.connection, :connected)
    await_state(channel, :attached)

    # RTP17i: Automatic re-entry sends ENTER for the member
    expect(captured_presence.length).to be >= 1

    reenter = captured_presence.find { |m| m.presence[0].action == presence_action(:enter) }
    expect(reenter).not_to be_nil

    close_client(client)
  end

  # UTS: realtime/unit/RTP17g/reentry-publishes-enter-with-data-0
  it 'RTP17g - Re-entry publishes ENTER with stored clientId and data',
     spec_error: 'a client with clientId "admin" calls enterClient("alice") and enterClient("bob"), which RTP15f ' \
                 'requires to fail: an identified client may only enterClient its own clientId' do
    channel_name = "test-RTP17g-#{random_id}"

    connection_count = 0
    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        conn.respond_with_success(action: :connected, connection_id: "conn-#{connection_count}")
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
          # Server echoes the presence event back to populate LocalPresenceMap
          msg.presence.each_with_index do |p, idx|
            mock_ws.send_to_client(
              action: :presence,
              channel: channel_name,
              connection_id: "conn-#{connection_count}",
              presence: [
                {
                  action: p.action,
                  client_id: p.client_id,
                  connection_id: "conn-#{connection_count}",
                  id: "conn-#{connection_count}:#{msg.msg_serial}:#{idx}",
                  timestamp: now_ms,
                  data: p.data
                }
              ]
            )
          end
        end
      end
    )

    # Use a non-wildcard clientId that has enterClient permission.
    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'admin', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Enter multiple members via enterClient
    channel.presence.enter_client('alice', 'alice-data')
    channel.presence.enter_client('bob', 'bob-data')

    expect(captured_presence.length).to eq(2)

    # Simulate disconnect and reconnect
    captured_presence = []
    connection_changes = record_state_changes(client.connection)
    mock_ws.active_connection.simulate_disconnect
    # NOTE: AWAIT_STATE DISCONNECTED in the specification; see await_state_change.
    await_state_change(connection_changes, :disconnected)

    await_state(client.connection, :connected)
    await_state(channel, :attached)

    # Both members re-entered with ENTER action and original data
    reentry_messages = captured_presence.select { |m| m.action == :presence }
    presence_items = []
    reentry_messages.each do |msg|
      msg.presence.each { |p| presence_items << p }
    end

    expect(presence_items.length).to be >= 2

    alice_reentry = presence_items.find { |p| p.client_id == 'alice' }
    bob_reentry = presence_items.find { |p| p.client_id == 'bob' }

    expect(alice_reentry).not_to be_nil
    expect(alice_reentry.action).to eq(presence_action(:enter))
    expect(alice_reentry.data).to eq('alice-data')

    expect(bob_reentry).not_to be_nil
    expect(bob_reentry.action).to eq(presence_action(:enter))
    expect(bob_reentry.data).to eq('bob-data')

    close_client(client)
  end

  # UTS: realtime/unit/RTP17g1/reentry-omits-id-new-connid-0
  it 'RTP17g1 - Re-entry omits id when connectionId changed' do
    channel_name = "test-RTP17g1-#{random_id}"

    connection_count = 0
    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        conn.respond_with_success(action: :connected, connection_id: "conn-#{connection_count}")
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
          # Server echoes the presence event back to populate LocalPresenceMap
          msg.presence.each_with_index do |p, idx|
            mock_ws.send_to_client(
              action: :presence,
              channel: channel_name,
              connection_id: "conn-#{connection_count}",
              presence: [
                {
                  action: p.action,
                  client_id: p.client_id || 'my-client',
                  connection_id: "conn-#{connection_count}",
                  id: "conn-#{connection_count}:#{msg.msg_serial}:#{idx}",
                  timestamp: now_ms,
                  data: p.data
                }
              ]
            )
          end
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.enter('hello')

    # First connection is conn-1
    expect(connection_count).to eq(1)

    # Disconnect and reconnect — new connectionId (conn-2)
    captured_presence = []
    connection_changes = record_state_changes(client.connection)
    mock_ws.active_connection.simulate_disconnect
    # NOTE: AWAIT_STATE DISCONNECTED in the specification; see await_state_change.
    await_state_change(connection_changes, :disconnected)

    await_state(client.connection, :connected)
    expect(connection_count).to eq(2)

    await_state(channel, :attached)

    # Re-entry message should NOT have id set because connectionId changed
    reentry = captured_presence.find { |m| m.action == :presence }
    expect(reentry).not_to be_nil

    reentry_presence = reentry.presence[0]
    expect(reentry_presence.action).to eq(presence_action(:enter))
    expect(reentry_presence.id).to be_nil # RTP17g1: id not set when connectionId changed
    expect(reentry_presence.data).to eq('hello')

    close_client(client)
  end

  # UTS: realtime/unit/RTP17i/no-reentry-with-resumed-flag-1
  it 'RTP17i - No re-entry when ATTACHED with RESUMED flag' do
    channel_name = "test-RTP17i-resumed-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(action: :connected, connection_id: 'conn-1', connection_key: 'key-1')
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
          # Server echoes the presence event back to populate LocalPresenceMap
          msg.presence.each_with_index do |p, idx|
            mock_ws.send_to_client(
              action: :presence,
              channel: channel_name,
              connection_id: 'conn-1',
              presence: [
                {
                  action: p.action,
                  client_id: p.client_id || 'my-client',
                  connection_id: 'conn-1',
                  id: "conn-1:#{msg.msg_serial}:#{idx}",
                  timestamp: now_ms,
                  data: p.data
                }
              ]
            )
          end
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.enter('hello')
    # NOTE: enter returns on the ACK; the echo the mock sends after it is processed here,
    # before the test clears the captured messages.
    process_pending_events

    # Clear captured
    captured_presence = []

    # Server sends ATTACHED with RESUMED flag while already attached
    # (e.g., after a brief transport-level reconnect that preserved the connection)
    mock_ws.send_to_client(
      action: :attached,
      channel: channel_name,
      flags: attach_flags(:resumed)
    )
    process_pending_events

    # No re-entry — RESUMED flag means the server still has our presence state
    expect(captured_presence.length).to eq(0)

    close_client(client)
  end

  # UTS: realtime/unit/RTP17e/failed-reentry-emits-update-error-0
  it 'RTP17e - Failed re-entry emits UPDATE with error' do
    channel_name = "test-RTP17e-#{random_id}"

    connection_count = 0
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_count += 1
        conn.respond_with_success(action: :connected, connection_id: "conn-#{connection_count}")
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          if connection_count == 1
            # First connection: ACK the enter and echo back the presence event
            mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
            msg.presence.each_with_index do |p, idx|
              mock_ws.send_to_client(
                action: :presence,
                channel: channel_name,
                connection_id: 'conn-1',
                presence: [
                  {
                    action: p.action,
                    client_id: p.client_id || 'my-client',
                    connection_id: 'conn-1',
                    id: "conn-1:#{msg.msg_serial}:#{idx}",
                    timestamp: now_ms,
                    data: p.data
                  }
                ]
              )
            end
          else
            # Second connection: NACK the re-entry
            mock_ws.send_to_client(
              action: :nack,
              msg_serial: msg.msg_serial,
              count: 1,
              error: { code: 40_160, status_code: 401, message: 'Presence denied' }
            )
          end
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.enter('hello')

    # Listen for channel UPDATE events with the re-entry failure error code.
    # Note: The ATTACHED state change itself may also emit an UPDATE event
    # (e.g., when transitioning from ATTACHED to ATTACHED with resumed=false).
    # Filter for the specific 91004 error code to distinguish re-entry failure.
    channel_events = []
    channel.on(:update) do |change|
      channel_events << change if !change.reason.nil? && change.reason.code == 91_004
    end

    # Disconnect and reconnect — re-entry will be NACKed
    connection_changes = record_state_changes(client.connection)
    mock_ws.active_connection.simulate_disconnect
    # NOTE: AWAIT_STATE DISCONNECTED in the specification; see await_state_change.
    await_state_change(connection_changes, :disconnected)

    await_state(client.connection, :connected)
    await_state(channel, :attached)

    # Wait for the re-entry NACK to be processed
    await_condition('the re-entry failure UPDATE') { channel_events.length >= 1 }

    expect(channel_events.length).to be >= 1

    update_event = channel_events[0]
    expect(update_event.resumed).to be(true)
    expect(update_event.reason).not_to be_nil
    expect(update_event.reason.code).to eq(91_004)
    expect(update_event.reason.message).to include('my-client')
    expect(update_event.reason.cause).not_to be_nil
    expect(update_event.reason.cause.code).to eq(40_160)

    close_client(client)
  end

  # UTS: realtime/unit/RTP17a/server-publishes-without-subscribe-0
  it 'RTP17a - Server publishes member regardless of subscribe capability' do
    channel_name = "test-RTP17a-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-1') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Channel with presence capability but no subscribe capability
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:presence))
        elsif msg.action == :presence
          # ACK the enter
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
          # Server delivers the presence event back to the client
          mock_ws.send_to_client(
            action: :presence,
            channel: channel_name,
            presence: [
              wire_presence(
                :enter,
                client_id: 'my-client',
                connection_id: 'conn-1',
                id: 'conn-1:0:0',
                timestamp: 1000
              )
            ]
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.enter
    # NOTE: enter returns on the ACK; the PRESENCE the mock sends after it is processed
    # here, before the map is read.
    process_pending_events

    # Check public presence map
    members = channel.presence.get(wait_for_sync: false)

    expect(members.length).to eq(1)
    expect(members[0].client_id).to eq('my-client')

    close_client(client)
  end
end
