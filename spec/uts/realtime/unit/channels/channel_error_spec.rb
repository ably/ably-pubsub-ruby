# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_error.md in ably/specification.
#
# Spec points: RTL14
#
# Listeners run on the client's dispatch thread. Each test lets the callbacks for an
# attach run (process_pending_events) before it starts recording, and before it reads
# what a listener recorded.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_error' do
  # UTS: realtime/unit/RTL14/attached-to-failed-0
  it 'RTL14 - Channel ERROR transitions ATTACHED channel to FAILED' do
    channel_name = "test-RTL14-attached-#{random_id}"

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

    # Server sends channel-scoped ERROR (e.g., permission revoked)
    mock_ws.active_connection.send_to_client(
      action: :error,
      channel: channel_name,
      error: { code: 40_160, status_code: 401, message: 'Not permitted' }
    )
    await_state(channel, :failed)

    # Channel transitioned to FAILED
    expect(channel.state).to eq(:failed)

    # errorReason is set
    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(40_160)
    expect(channel.error_reason.status_code).to eq(401)
    expect(channel.error_reason.message).to include('Not permitted')

    # State change event emitted
    expect(channel_state_changes.length).to eq(1)
    expect(channel_state_changes[0].current).to eq(:failed)
    expect(channel_state_changes[0].previous).to eq(:attached)
    expect(channel_state_changes[0].reason).not_to be_nil
    expect(channel_state_changes[0].reason.code).to eq(40_160)

    # Connection stays open (channel-scoped ERROR does NOT close connection)
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTL14/attaching-to-failed-1
  it 'RTL14 - Channel ERROR transitions ATTACHING channel to FAILED' do
    channel_name = "test-RTL14-attaching-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Respond with channel ERROR instead of ATTACHED
          mock_ws.send_to_client(
            action: :error,
            channel: msg.channel,
            error: { code: 40_160, status_code: 401, message: 'Not permitted' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Attach should fail
    error = nil
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    # Channel is in FAILED state
    expect(channel.state).to eq(:failed)

    # errorReason is set
    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(40_160)

    # The error from attach() matches the channel error
    expect(error.code).to eq(40_160)

    # Connection stays open
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTL14/pending-detach-error-2
  it 'RTL14 - Channel ERROR completes pending detach with error' do
    channel_name = "test-RTL14-detaching-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: msg.channel)
        elsif msg.action == :detach
          # Respond with ERROR instead of DETACHED
          mock_ws.send_to_client(
            action: :error,
            channel: msg.channel,
            error: { code: 90_198, status_code: 500, message: 'Detach failed' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)

    # Detach should fail
    error = nil
    expect { channel.detach }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    # Channel is in FAILED state (not DETACHED)
    expect(channel.state).to eq(:failed)

    # errorReason is set
    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(90_198)

    # The error from detach() matches
    expect(error.code).to eq(90_198)

    # Connection stays open
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTL14/other-channels-unaffected-3
  it 'RTL14 - Channel ERROR does not affect other channels' do
    channel_name_a = "test-RTL14-a-#{random_id}"
    channel_name_b = "test-RTL14-b-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: msg.channel) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel_a = client.channels.get(channel_name_a)
    channel_b = client.channels.get(channel_name_b)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel_a.attach
    channel_b.attach
    expect(channel_a.state).to eq(:attached)
    expect(channel_b.state).to eq(:attached)

    # Send ERROR only for channel A
    mock_ws.active_connection.send_to_client(
      action: :error,
      channel: channel_name_a,
      error: { code: 40_160, status_code: 401, message: 'Not permitted' }
    )
    await_state(channel_a, :failed)

    # Channel A is FAILED
    expect(channel_a.state).to eq(:failed)
    expect(channel_a.error_reason).not_to be_nil

    # Channel B is unaffected
    expect(channel_b.state).to eq(:attached)
    expect(channel_b.error_reason).to be_nil

    # Connection stays open
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTL14/cancels-pending-timers-4
  it 'RTL14 - Channel ERROR cancels pending timers' do
    channel_name = "test-RTL14-timers-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          mock_ws.send_to_client(action: :attached, channel: msg.channel) if attach_count == 1
          # Don't respond to subsequent attaches
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      realtime_request_timeout: 0.1,
      channel_retry_timeout: 0.2
    )
    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(attach_count).to eq(1)

    # Trigger server-initiated DETACHED -> reattach -> timeout -> SUSPENDED
    mock_ws.active_connection.send_to_client(
      action: :detached,
      channel: channel_name,
      error: { code: 90_198, status_code: 500, message: 'Detach' }
    )
    advance_time(150)
    await_state(channel, :suspended)

    # Channel retry timer is now pending (channelRetryTimeout = 200ms)
    # Send ERROR before the retry fires
    mock_ws.active_connection.send_to_client(
      action: :error,
      channel: channel_name,
      error: { code: 40_160, status_code: 401, message: 'Not permitted' }
    )
    await_state(channel, :failed)

    attach_count_after_error = attach_count

    # Advance time well past the channelRetryTimeout
    advance_time(500)

    # Channel remains FAILED - no retry was attempted
    expect(channel.state).to eq(:failed)
    expect(attach_count).to eq(attach_count_after_error)
    close_client(client)
  end
end
