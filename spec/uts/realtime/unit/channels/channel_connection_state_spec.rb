# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_connection_state.md in ably/specification.
#
# Spec points: RTL3, RTL3a, RTL3b, RTL3c, RTL3d, RTL3e, RTL4c1
#
# Listeners run on the client's dispatch thread. Each test lets the callbacks for an
# attach run (process_pending_events) before it starts recording, and before it reads
# what a listener recorded.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_connection_state' do
  def connected_with_connection_key
    {
      action: :connected,
      connection_id: 'connection-id',
      connection_key: 'connection-key',
      connection_details: {
        connection_key: 'connection-key',
        max_idle_interval: 15_000,
        connection_state_ttl: 120_000
      }
    }
  end

  # UTS: realtime/unit/RTL3e/disconnected-attached-noop-0
  it 'RTL3e - DISCONNECTED has no effect on ATTACHED channel',
     spec_error: 'asserts no channel state change once the connection is DISCONNECTED, but the mock accepts ' \
                 'the immediate reconnect RTN15a requires, and on CONNECTED RTL3d moves the channel to ATTACHING' do
    channel_name = "test-RTL3e-attached-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: msg.channel) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)
    process_pending_events

    # Record channel state changes from this point
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # NOTE: the client reconnects at once (RTN15a), so DISCONNECTED is transient and
    # await_state, which processes every pending event first, could miss it. The test
    # waits for a recorded change to DISCONNECTED instead.
    connection_changes = record_state_changes(client.connection)

    # Simulate transport failure - connection goes to DISCONNECTED
    mock_ws.active_connection.simulate_disconnect
    await_condition('connection DISCONNECTED') { connection_changes.any? { |c| c.current == :disconnected } }

    # Channel state must remain ATTACHED
    expect(channel.state).to eq(:attached)

    # No channel state change events should have been emitted
    expect(channel_state_changes.length).to eq(0)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3e/disconnected-attaching-noop-1
  it 'RTL3e - DISCONNECTED has no effect on ATTACHING channel' do
    channel_name = "test-RTL3e-attaching-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Do NOT respond - leave channel in ATTACHING state
          nil
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach but don't await - server won't respond
    in_background { channel.attach }
    await_state(channel, :attaching)

    # Record channel state changes from this point
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # NOTE: the client reconnects at once (RTN15a), so DISCONNECTED is transient and
    # await_state, which processes every pending event first, could miss it. The test
    # waits for a recorded change to DISCONNECTED instead.
    connection_changes = record_state_changes(client.connection)

    # Simulate transport failure - connection goes to DISCONNECTED
    mock_ws.active_connection.simulate_disconnect
    await_condition('connection DISCONNECTED') { connection_changes.any? { |c| c.current == :disconnected } }

    # Channel state must remain ATTACHING
    expect(channel.state).to eq(:attaching)

    # No channel state change events should have been emitted
    expect(channel_state_changes.length).to eq(0)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3a/failed-attached-to-failed-0
  it 'RTL3a - FAILED connection transitions ATTACHED channel to FAILED' do
    channel_name = "test-RTL3a-attached-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: msg.channel) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)
    process_pending_events

    # Record channel state changes
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Server sends a fatal connection-level ERROR
    mock_ws.active_connection.send_to_client_and_close(
      action: :error,
      error: { code: 40_198, status_code: 403, message: 'Account disabled' }
    )
    await_state(client.connection, :failed)

    expect(channel.state).to eq(:failed)
    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(40_198)

    # Channel state change event was emitted
    expect(channel_state_changes.length).to be >= 1
    failed_change = channel_state_changes.find { |c| c.current == :failed }
    expect(failed_change).not_to be_nil
    expect(failed_change.previous).to eq(:attached)
    expect(failed_change.reason).not_to be_nil
    expect(failed_change.reason.code).to eq(40_198)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3a/failed-attaching-to-failed-1
  it 'RTL3a - FAILED connection transitions ATTACHING channel to FAILED' do
    channel_name = "test-RTL3a-attaching-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Do NOT respond - leave channel in ATTACHING state
          nil
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach but don't await - server won't respond
    attach_future = in_background { channel.attach }
    await_state(channel, :attaching)

    # Record channel state changes
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Server sends a fatal connection-level ERROR
    mock_ws.active_connection.send_to_client_and_close(
      action: :error,
      error: { code: 40_198, status_code: 403, message: 'Account disabled' }
    )
    await_state(client.connection, :failed)

    # The pending attach should fail
    expect { attach_future.value }.to raise_error(Ably::Exceptions::BaseAblyException)
    process_pending_events

    expect(channel.state).to eq(:failed)
    expect(channel.error_reason).not_to be_nil

    failed_change = channel_state_changes.find { |c| c.current == :failed }
    expect(failed_change).not_to be_nil
    expect(failed_change.previous).to eq(:attaching)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3a/other-states-unaffected-2
  it 'RTL3a - Channels in other states are unaffected by FAILED connection' do
    initialized_channel_name = "test-RTL3a-init-#{random_id}"
    detached_channel_name = "test-RTL3a-detached-#{random_id}"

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
    initialized_channel = client.channels.get(initialized_channel_name)
    detached_channel = client.channels.get(detached_channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Leave initialized_channel in INITIALIZED state (never attach)
    expect(initialized_channel.state).to eq(:initialized)

    # Attach then detach to get to DETACHED state
    detached_channel.attach
    detached_channel.detach
    expect(detached_channel.state).to eq(:detached)
    process_pending_events

    # Record state changes on both channels
    init_changes = []
    detached_changes = []
    initialized_channel.on { |change| init_changes << change }
    detached_channel.on { |change| detached_changes << change }

    # Server sends a fatal connection-level ERROR
    mock_ws.active_connection.send_to_client_and_close(
      action: :error,
      error: { code: 40_198, status_code: 403, message: 'Account disabled' }
    )
    await_state(client.connection, :failed)

    # Channels not in ATTACHING/ATTACHED should be unaffected
    expect(initialized_channel.state).to eq(:initialized)
    expect(detached_channel.state).to eq(:detached)
    expect(init_changes.length).to eq(0)
    expect(detached_changes.length).to eq(0)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3b/closed-attached-to-detached-0
  it 'RTL3b - CLOSED connection transitions ATTACHED channel to DETACHED' do
    channel_name = "test-RTL3b-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: msg.channel) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)
    process_pending_events

    # Record channel state changes
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Close the connection
    # NOTE: the mock's handler never answers CLOSE with CLOSED, so the client reaches
    # CLOSED only when its realtimeRequestTimeout (10 s by default, RTN12b) runs out,
    # after await_state has given up at 5 s.
    in_background { client.close }
    await_state(client.connection, :closed)

    expect(channel.state).to eq(:detached)

    detached_change = channel_state_changes.find { |c| c.current == :detached }
    expect(detached_change).not_to be_nil
    expect(detached_change.previous).to eq(:attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3b/closed-attaching-to-detached-1
  it 'RTL3b - CLOSED connection transitions ATTACHING channel to DETACHED' do
    channel_name = "test-RTL3b-attaching-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Do NOT respond - leave channel in ATTACHING state
          nil
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach but don't await - server won't respond
    attach_future = in_background { channel.attach }
    await_state(channel, :attaching)

    # Record channel state changes
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Close the connection
    # NOTE: as in closed-attached-to-detached-0, nothing answers the client's CLOSE.
    in_background { client.close }
    await_state(client.connection, :closed)

    # The pending attach should fail
    expect { attach_future.value }.to raise_error(Ably::Exceptions::BaseAblyException)
    process_pending_events

    expect(channel.state).to eq(:detached)

    detached_change = channel_state_changes.find { |c| c.current == :detached }
    expect(detached_change).not_to be_nil
    expect(detached_change.previous).to eq(:attaching)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3c/suspended-attached-to-suspended-0
  it 'RTL3c - SUSPENDED connection transitions ATTACHED channel to SUSPENDED' do
    channel_name = "test-RTL3c-#{random_id}"

    enable_fake_timers

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_with_connection_key) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: msg.channel) if msg.action == :attach
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      fallback_hosts: [],
      disconnected_retry_timeout: 1
    )
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)
    process_pending_events

    # Record channel state changes
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Simulate disconnect - all reconnection attempts will fail
    mock_ws.on_connection_attempt = ->(conn) { conn.respond_with_refused }
    mock_ws.active_connection.simulate_disconnect

    # Connection must exhaust disconnectedRetryTimeout retries within connectionStateTtl
    # to transition from DISCONNECTED to SUSPENDED. The total time advance must exceed
    # connectionStateTtl (from connectionDetails, per RTN21).
    30.times do
      advance_time(5000)
      break if client.connection.state == :suspended
    end

    await_state(client.connection, :suspended)

    expect(channel.state).to eq(:suspended)

    suspended_change = channel_state_changes.find { |c| c.current == :suspended }
    expect(suspended_change).not_to be_nil
    expect(suspended_change.previous).to eq(:attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3c/suspended-attaching-to-suspended-1
  it 'RTL3c - SUSPENDED connection transitions ATTACHING channel to SUSPENDED' do
    channel_name = "test-RTL3c-attaching-#{random_id}"

    enable_fake_timers

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_with_connection_key) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Do NOT respond - leave channel in ATTACHING state
          nil
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      fallback_hosts: [],
      disconnected_retry_timeout: 1
    )
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach but don't await - server won't respond
    in_background { channel.attach }
    await_state(channel, :attaching)

    # Record channel state changes
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Simulate disconnect - all reconnection attempts will fail
    mock_ws.on_connection_attempt = ->(conn) { conn.respond_with_refused }
    mock_ws.active_connection.simulate_disconnect

    # Connection must exhaust disconnectedRetryTimeout retries within connectionStateTtl
    # to transition from DISCONNECTED to SUSPENDED. The total time advance must exceed
    # connectionStateTtl (from connectionDetails, per RTN21).
    30.times do
      advance_time(5000)
      break if client.connection.state == :suspended
    end

    await_state(client.connection, :suspended)

    expect(channel.state).to eq(:suspended)

    suspended_change = channel_state_changes.find { |c| c.current == :suspended }
    expect(suspended_change).not_to be_nil
    expect(suspended_change.previous).to eq(:attaching)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3d/reattach-attached-with-serial-0
  it 'RTL3d, RTL4c1 - CONNECTED connection re-attaches ATTACHED channels with channelSerial' do
    channel_name = "test-RTL3d-attached-#{random_id}"
    attach_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_messages << msg
          mock_ws.send_to_client(action: :attached, channel: msg.channel, channel_serial: 'serial-001')
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      disconnected_retry_timeout: 0.1
    )
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)
    expect(attach_messages.length).to eq(1)
    process_pending_events

    # Record channel state changes
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Simulate disconnect
    mock_ws.active_connection.simulate_disconnect

    # Wait for reconnection and re-attach
    await_state(client.connection, :connected)
    await_state(channel, :attached)

    expect(channel.state).to eq(:attached)

    # A second ATTACH message was sent for the re-attach
    expect(attach_messages.length).to eq(2)

    # RTL4c1: The re-attach ATTACH message must include the channelSerial
    # from the previous ATTACHED response
    expect(attach_messages[1].channel_serial).to eq('serial-001')

    # Channel transitioned through ATTACHING during re-attach
    expect(channel_state_changes.map(&:current)).to contain_in_order(:attaching, :attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3d/reattach-suspended-channels-1
  it 'RTL3d - CONNECTED connection re-attaches SUSPENDED channels' do
    channel_name = "test-RTL3d-suspended-#{random_id}"
    attach_message_count = 0

    enable_fake_timers

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_with_connection_key) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_message_count += 1
          mock_ws.send_to_client(action: :attached, channel: msg.channel)
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      fallback_hosts: [],
      disconnected_retry_timeout: 1,
      suspended_retry_timeout: 2
    )
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)
    expect(attach_message_count).to eq(1)

    # Simulate disconnect - all reconnection attempts will fail
    mock_ws.on_connection_attempt = ->(conn) { conn.respond_with_refused }
    mock_ws.active_connection.simulate_disconnect

    # Connection must exhaust disconnectedRetryTimeout retries within connectionStateTtl
    # to transition from DISCONNECTED to SUSPENDED. The total time advance must exceed
    # connectionStateTtl (from connectionDetails, per RTN21).
    30.times do
      advance_time(5000)
      break if client.connection.state == :suspended
    end

    await_state(client.connection, :suspended)
    expect(channel.state).to eq(:suspended)

    # Record channel state changes from this point
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # Allow reconnection to succeed
    mock_ws.on_connection_attempt = ->(conn) { conn.respond_with_success(connected_message) }

    # Advance time past suspendedRetryTimeout to trigger retry
    10.times do
      advance_time(2500)
      break if client.connection.state == :connected
    end

    await_state(client.connection, :connected)
    await_state(channel, :attached)

    expect(channel.state).to eq(:attached)

    # An ATTACH message was sent for the re-attach
    expect(attach_message_count).to be >= 2

    # Channel transitioned from SUSPENDED through ATTACHING to ATTACHED
    expect(channel_state_changes.map(&:current)).to contain_in_order(:attaching, :attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3d/init-detached-not-reattached-2
  it 'RTL3d - Channels in INITIALIZED or DETACHED are not re-attached on CONNECTED' do
    initialized_channel_name = "test-RTL3d-init-#{random_id}"
    detached_channel_name = "test-RTL3d-detached-#{random_id}"
    attach_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_messages << msg
          mock_ws.send_to_client(action: :attached, channel: msg.channel)
        elsif msg.action == :detach
          mock_ws.send_to_client(action: :detached, channel: msg.channel)
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      disconnected_retry_timeout: 0.1
    )
    initialized_channel = client.channels.get(initialized_channel_name)
    detached_channel = client.channels.get(detached_channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Leave initialized_channel in INITIALIZED state
    expect(initialized_channel.state).to eq(:initialized)

    # Attach then detach to get to DETACHED state
    detached_channel.attach
    detached_channel.detach
    expect(detached_channel.state).to eq(:detached)
    process_pending_events

    attach_count_before = attach_messages.length

    # Record state changes
    init_changes = []
    detached_changes = []
    initialized_channel.on { |change| init_changes << change }
    detached_channel.on { |change| detached_changes << change }

    # Simulate disconnect and reconnect
    mock_ws.active_connection.simulate_disconnect
    await_state(client.connection, :connected)

    # Neither channel should have been re-attached
    expect(initialized_channel.state).to eq(:initialized)
    expect(detached_channel.state).to eq(:detached)
    expect(init_changes.length).to eq(0)
    expect(detached_changes.length).to eq(0)

    # No new ATTACH messages for these channels
    # NOTE: the specification records attach_count_after but never asserts on it.
    _attach_count_after = attach_messages.length
    new_attach_channels = attach_messages[attach_count_before..].map(&:channel)
    expect(new_attach_channels).not_to include(initialized_channel_name)
    expect(new_attach_channels).not_to include(detached_channel_name)
    close_client(client)
  end

  # UTS: realtime/unit/RTL3d/multiple-channels-reattached-3
  it 'RTL3d - Multiple channels re-attached on CONNECTED' do
    channel1_name = "test-RTL3d-multi1-#{random_id}"
    channel2_name = "test-RTL3d-multi2-#{random_id}"
    attach_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_messages << msg
          mock_ws.send_to_client(action: :attached, channel: msg.channel)
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      disconnected_retry_timeout: 0.1
    )
    channel1 = client.channels.get(channel1_name)
    channel2 = client.channels.get(channel2_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel1.attach
    channel2.attach
    expect(channel1.state).to eq(:attached)
    expect(channel2.state).to eq(:attached)

    attach_count_before = attach_messages.length

    # Simulate disconnect and reconnect
    mock_ws.active_connection.simulate_disconnect
    await_state(client.connection, :connected)

    await_state(channel1, :attached)
    await_state(channel2, :attached)

    expect(channel1.state).to eq(:attached)
    expect(channel2.state).to eq(:attached)

    # Both channels should have received new ATTACH messages
    new_attach_channels = attach_messages[attach_count_before..].map(&:channel)
    expect(new_attach_channels).to include(channel1_name)
    expect(new_attach_channels).to include(channel2_name)
    close_client(client)
  end
end
