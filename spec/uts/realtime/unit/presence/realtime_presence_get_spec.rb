# frozen_string_literal: true

# Derived from uts/realtime/unit/presence/realtime_presence_get.md in ably/specification.
#
# Spec points: RTP11, RTP11a, RTP11b, RTP11c, RTP11c1, RTP11c2, RTP11c3, RTP11d

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/presence/realtime_presence_get' do
  # TP2: a presence action as its number on the wire.
  def presence_action(name)
    %i[absent present enter leave update].index(name)
  end

  # A PresenceMessage as the server sends it, for a ProtocolMessage's +presence+ field.
  def wire_presence(action, **fields)
    { action: presence_action(action) }.merge(fields)
  end

  # UTS: realtime/unit/RTP11a/get-returns-members-single-sync-0
  it 'RTP11a - get returns current members (single-message sync)' do
    channel_name = "test-RTP11a-single-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-1') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Send ATTACHED with HAS_PRESENCE but do NOT send SYNC yet
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Start get() — sync has not arrived yet, so this must wait
    get_future = in_background { channel.presence.get }
    await_blocked(get_future)

    # Verify the get has not resolved yet (sync still pending)
    expect(get_future).to be_alive

    # Now send a single-message SYNC (channelSerial with empty cursor = complete)
    mock_ws.send_to_client(
      action: :sync,
      channel: channel_name,
      channel_serial: 'seq1:',
      presence: [
        wire_presence(:present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100, data: 'a'),
        wire_presence(:present, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100, data: 'b')
      ]
    )

    members = get_future.value

    expect(members.length).to eq(2)
    client_ids = members.map(&:client_id).sort
    expect(client_ids).to eq(%w[alice bob])

    close_client(client)
  end

  # UTS: realtime/unit/RTP11a/get-waits-for-multi-sync-1
  it 'RTP11a, RTP11c1 - get waits for multi-message sync' do
    channel_name = "test-RTP11c1-multi-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-1') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Send ATTACHED with HAS_PRESENCE but do NOT send SYNC yet
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Start get() — sync has not arrived yet
    get_future = in_background { channel.presence.get }
    await_blocked(get_future)

    # Verify the get has not resolved yet
    expect(get_future).to be_alive

    # Send first SYNC message (non-empty cursor = more to come)
    mock_ws.send_to_client(
      action: :sync,
      channel: channel_name,
      channel_serial: 'seq1:cursor1',
      presence: [
        wire_presence(:present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100)
      ]
    )
    process_pending_events

    # get() should still be waiting — sync not complete
    expect(get_future).to be_alive

    # Send final SYNC message (empty cursor = sync complete)
    mock_ws.send_to_client(
      action: :sync,
      channel: channel_name,
      channel_serial: 'seq1:',
      presence: [
        wire_presence(:present, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100)
      ]
    )

    members = get_future.value

    # Both alice (from first SYNC message) and bob (from second) are present
    expect(members.length).to eq(2)
    client_ids = members.map(&:client_id).sort
    expect(client_ids).to eq(%w[alice bob])

    close_client(client)
  end

  # UTS: realtime/unit/RTP11c1/get-no-wait-returns-immediately-0
  it 'RTP11c1 - get with waitForSync=false returns immediately' do
    channel_name = "test-RTP11c1-nowait-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-1') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
          # Start SYNC but don't complete it (cursor is non-empty)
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
    # NOTE: attach returns once ATTACHED is processed; the SYNC the mock sends straight
    # after it is processed here, before get reads the map.
    process_pending_events

    # Sync is in progress but we don't wait
    members = channel.presence.get(wait_for_sync: false)

    # Returns what's available so far (may be incomplete)
    expect(members.length).to eq(1)
    expect(members[0].client_id).to eq('alice')

    close_client(client)
  end

  # UTS: realtime/unit/RTP11c2/get-filtered-by-clientid-0
  it 'RTP11c2 - get filtered by clientId' do
    channel_name = "test-RTP11c2-#{random_id}"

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
              wire_presence(:present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100),
              wire_presence(:present, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100),
              wire_presence(:present, client_id: 'alice', connection_id: 'c3', id: 'c3:0:0', timestamp: 100)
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

    members = channel.presence.get(client_id: 'alice')

    # Only alice entries returned (from two different connections)
    expect(members.length).to eq(2)
    expect(members).to all(have_attributes(client_id: 'alice'))

    close_client(client)
  end

  # UTS: realtime/unit/RTP11c3/get-filtered-by-connectionid-0
  it 'RTP11c3 - get filtered by connectionId' do
    channel_name = "test-RTP11c3-#{random_id}"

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
              wire_presence(:present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100),
              wire_presence(:present, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100),
              wire_presence(:present, client_id: 'carol', connection_id: 'c1', id: 'c1:0:1', timestamp: 100)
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

    members = channel.presence.get(connection_id: 'c1')

    # Only members from connection c1 (alice and carol)
    expect(members.length).to eq(2)
    expect(members).to all(have_attributes(connection_id: 'c1'))

    close_client(client)
  end

  # UTS: realtime/unit/RTP11b/get-implicitly-attaches-0
  it 'RTP11b - get implicitly attaches channel' do
    channel_name = "test-RTP11b-#{random_id}"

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

    expect(channel.state).to eq(:initialized)

    # NOTE: wait_for_sync: false skips only the wait for the SYNC; get still waits for the
    # implicit attach (RTP11e, RTL33b), which the mock answers at once.
    members = channel.presence.get(wait_for_sync: false)

    expect(channel.state).to eq(:attached)
    expect(members).not_to be_nil

    close_client(client)
  end

  # UTS: realtime/unit/RTP11d/get-suspended-errors-default-0
  it 'RTP11d - get on SUSPENDED channel errors by default' do
    channel_name = "test-RTP11d-#{random_id}"

    enable_fake_timers

    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        if connection_attempt_count == 1
          conn.respond_with_success(
            action: :connected,
            connection_id: 'conn-1',
            connection_details: { connection_state_ttl: 5000 }
          )
        else
          # Refuse all reconnection attempts so the connection enters SUSPENDED
          conn.respond_with_refused
        end
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
          # Deliver a member via SYNC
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

    client = realtime_client(
      mock_ws,
      key: 'fake.key:secret',
      auto_connect: false,
      disconnected_retry_timeout: 0.5
    )
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Simulate channel becoming SUSPENDED. The transport drop leaves the connection
    # DISCONNECTED; the channel becomes SUSPENDED once the connection does (RTL3c),
    # after connectionStateTtl (RTN14e)
    mock_ws.active_connection.simulate_disconnect

    15.times do
      advance_time(2000)
      break if client.connection.state == :suspended
    end

    await_state(client.connection, :suspended)
    await_state(channel, :suspended)

    # Default get (waitForSync=true) should error
    error = nil
    expect { channel.presence.get }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(error).not_to be_nil
    expect(error.code).to eq(91_005)

    close_client(client)
  end

  # UTS: realtime/unit/RTP11d/get-suspended-no-wait-returns-1
  it 'RTP11d - get on SUSPENDED channel with waitForSync=false returns members' do
    channel_name = "test-RTP11d-nowait-#{random_id}"

    enable_fake_timers

    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        if connection_attempt_count == 1
          conn.respond_with_success(
            action: :connected,
            connection_id: 'conn-1',
            connection_details: { connection_state_ttl: 5000 }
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
              wire_presence(:present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100)
            ]
          )
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'fake.key:secret',
      auto_connect: false,
      disconnected_retry_timeout: 0.5
    )
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Simulate channel becoming SUSPENDED. The transport drop leaves the connection
    # DISCONNECTED; the channel becomes SUSPENDED once the connection does (RTL3c),
    # after connectionStateTtl (RTN14e)
    mock_ws.active_connection.simulate_disconnect

    15.times do
      advance_time(2000)
      break if client.connection.state == :suspended
    end

    await_state(client.connection, :suspended)
    await_state(channel, :suspended)

    # waitForSync=false returns what's in the PresenceMap
    members = channel.presence.get(wait_for_sync: false)

    expect(members.length).to eq(1)
    expect(members[0].client_id).to eq('alice')

    close_client(client)
  end
end
