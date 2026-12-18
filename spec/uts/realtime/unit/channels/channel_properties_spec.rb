# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_properties.md in ably/specification.
#
# Spec points: RTL15, RTL15b, RTL15b1, RTL15b2, RTL15c
#
# ChannelProperties keeps its 2.x readers, attach_serial and channel_serial.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_properties' do
  # UTS: realtime/unit/RTL15c/attach-serial-from-attached-0
  it 'RTL15c - attachSerial is updated from non-resumed ATTACHED message' do
    channel_name = "test-RTL15c-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          # No RESUMED flag, so resumed is false
          mock_ws.send_to_client(
            action: :attached,
            channel: msg.channel,
            channel_serial: "attach-serial-#{attach_count}"
          )
        elsif msg.action == :detach
          mock_ws.send_to_client(
            action: :detached,
            channel: msg.channel
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    # Before connecting, attachSerial should be unset
    expect(channel.properties.attach_serial).to be_nil

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Attach
    channel.attach

    # attachSerial set from ATTACHED response
    expect(channel.properties.attach_serial).to eq('attach-serial-1')

    # Detach and reattach to get a new attachSerial
    channel.detach
    channel.attach

    # attachSerial updated from second ATTACHED response
    expect(channel.properties.attach_serial).to eq('attach-serial-2')
    close_client(client)
  end

  # UTS: realtime/unit/RTL15c/attach-serial-server-reattach-1
  it 'RTL15c - attachSerial updated on server-initiated non-resumed reattach' do
    channel_name = "test-RTL15c-update-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: msg.channel,
            channel_serial: 'initial-serial'
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.properties.attach_serial).to eq('initial-serial')

    # Server sends unsolicited ATTACHED without the RESUMED flag (e.g. RTL12 update)
    mock_ws.active_connection.send_to_client(
      action: :attached,
      channel: channel_name,
      channel_serial: 'updated-serial'
    )
    await_condition('attachSerial "updated-serial"') { channel.properties.attach_serial == 'updated-serial' }

    expect(channel.properties.attach_serial).to eq('updated-serial')
    close_client(client)
  end

  # UTS: realtime/unit/RTL15c/attach-serial-not-updated-resumed-2
  it 'RTL15c - attachSerial not updated from resumed ATTACHED message' do
    channel_name = "test-RTL15c-resumed-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: msg.channel,
            channel_serial: 'initial-serial'
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.properties.attach_serial).to eq('initial-serial')

    # Server sends unsolicited ATTACHED WITH the RESUMED flag
    # (successful resume, no loss of continuity)
    mock_ws.active_connection.send_to_client(
      action: :attached,
      channel: channel_name,
      channel_serial: 'resumed-serial',
      flags: attach_flags(:resumed)
    )

    # channelSerial is updated per RTL15b regardless of the RESUMED flag,
    # confirming the message has been processed
    await_condition('channelSerial "resumed-serial"') { channel.properties.channel_serial == 'resumed-serial' }

    # attachSerial must be unchanged, since the ATTACHED message had resumed=true
    expect(channel.properties.attach_serial).to eq('initial-serial')
    close_client(client)
  end

  # UTS: realtime/unit/RTL15b/channel-serial-from-attached-0
  it 'RTL15b - channelSerial updated from ATTACHED message' do
    channel_name = "test-RTL15b-attached-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: msg.channel,
            channel_serial: 'serial-001'
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    # Before attach, channelSerial should be unset
    expect(channel.properties.channel_serial).to be_nil

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach

    expect(channel.properties.channel_serial).to eq('serial-001')
    close_client(client)
  end

  # UTS: realtime/unit/RTL15b/channel-serial-from-messages-1
  it 'RTL15b - channelSerial updated from MESSAGE and PRESENCE actions' do
    channel_name = "test-RTL15b-messages-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: msg.channel,
            channel_serial: 'serial-001'
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.properties.channel_serial).to eq('serial-001')

    # Server sends MESSAGE with channelSerial
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      channel_serial: 'serial-002',
      messages: [
        { name: 'event', data: 'data' }
      ]
    )
    await_condition('channelSerial "serial-002"') { channel.properties.channel_serial == 'serial-002' }

    # Server sends PRESENCE with channelSerial
    mock_ws.active_connection.send_to_client(
      action: :presence,
      channel: channel_name,
      channel_serial: 'serial-003'
    )
    await_condition('channelSerial "serial-003"') { channel.properties.channel_serial == 'serial-003' }

    expect(channel.properties.channel_serial).to eq('serial-003')
    close_client(client)
  end

  # UTS: realtime/unit/RTL15b/serial-not-updated-empty-2
  it 'RTL15b - channelSerial not updated when field is not populated' do
    channel_name = "test-RTL15b-noupdate-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: msg.channel,
            channel_serial: 'serial-001'
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.properties.channel_serial).to eq('serial-001')

    # Server sends MESSAGE without channelSerial
    mock_ws.active_connection.send_to_client(
      action: :message,
      channel: channel_name,
      messages: [
        { name: 'event', data: 'data' }
      ]
    )

    # NOTE: the specification asserts at once. Processing pending events first makes sure
    # the client has handled the MESSAGE, so the assertion can fail.
    process_pending_events

    # channelSerial should remain unchanged
    expect(channel.properties.channel_serial).to eq('serial-001')
    close_client(client)
  end

  # UTS: realtime/unit/RTL15b/serial-not-updated-irrelevant-3
  it 'RTL15b - channelSerial not updated from irrelevant actions' do
    channel_name = "test-RTL15b-irrelevant-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          mock_ws.send_to_client(
            action: :attached,
            channel: msg.channel,
            channel_serial: 'serial-001'
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.properties.channel_serial).to eq('serial-001')

    # Server sends DETACHED with a channelSerial field
    # (RTL13a will trigger reattach, but the DETACHED itself should not update channelSerial)
    # Record channelSerial before the DETACHED
    _serial_before = channel.properties.channel_serial # recorded by the specification, never asserted

    mock_ws.active_connection.send_to_client(
      action: :detached,
      channel: channel_name,
      channel_serial: 'serial-should-not-apply',
      error: { code: 90198, status_code: 500, message: 'Detached' }
    )

    # Wait for the reattach to complete (RTL13a)
    await_state(channel, :attached)

    # channelSerial should be from the new ATTACHED, not from DETACHED
    # The DETACHED action should not have updated channelSerial
    # (RTL15b2 clears it on DETACHED/FAILED, then ATTACHED sets it fresh)
    expect(attach_count).to eq(2)
    expect(channel.properties.channel_serial).to eq('serial-001')
    close_client(client)
  end

  # UTS: realtime/unit/RTL15b2/serial-cleared-detached-0
  it 'RTL15b2 - channelSerial cleared on DETACHED state' do
    channel_name = "test-RTL15b1-detached-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: msg.channel,
            channel_serial: 'serial-001'
          )
        elsif msg.action == :detach
          mock_ws.send_to_client(
            action: :detached,
            channel: msg.channel
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.properties.channel_serial).to eq('serial-001')

    channel.detach

    expect(channel.state).to eq(:detached)
    expect(channel.properties.channel_serial).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTL15b2/serial-retained-suspended-1
  it 'RTL15b2 - channelSerial retained in SUSPENDED state' do
    channel_name = "test-RTL15b2-suspended-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          if attach_count == 1
            mock_ws.send_to_client(
              action: :attached,
              channel: msg.channel,
              channel_serial: 'serial-001'
            )
          end
          # Don't respond to second attach (causes timeout -> SUSPENDED)
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      realtime_request_timeout: 0.1
    )
    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.properties.channel_serial).to eq('serial-001')

    # Trigger server-initiated DETACHED -> reattach attempt that will timeout
    mock_ws.active_connection.send_to_client(
      action: :detached,
      channel: channel_name,
      error: { code: 90198, status_code: 500, message: 'Detached' }
    )
    await_state(channel, :attaching)

    # Let attach timeout -> SUSPENDED
    advance_time(150)
    await_state(channel, :suspended)

    expect(channel.state).to eq(:suspended)
    # RTL15b2: channelSerial is retained through SUSPENDED, not cleared
    expect(channel.properties.channel_serial).to eq('serial-001')
    close_client(client)
  end

  # UTS: realtime/unit/RTL15b2/serial-cleared-failed-2
  it 'RTL15b2 - channelSerial cleared on FAILED state' do
    channel_name = "test-RTL15b2-failed-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: msg.channel,
            channel_serial: 'serial-001'
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.properties.channel_serial).to eq('serial-001')

    # Server sends channel ERROR -> FAILED
    mock_ws.active_connection.send_to_client(
      action: :error,
      channel: channel_name,
      error: { code: 40160, status_code: 401, message: 'Not permitted' }
    )
    await_state(channel, :failed)

    expect(channel.state).to eq(:failed)
    expect(channel.properties.channel_serial).to be_nil
    close_client(client)
  end
end
