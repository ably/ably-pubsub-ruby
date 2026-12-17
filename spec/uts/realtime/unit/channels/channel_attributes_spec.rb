# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_attributes.md in ably/specification.
#
# Spec points: RTL23, RTL24, RTL4c

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_attributes' do
  def connected_with_connection_key(conn)
    conn.respond_with_success
    conn.send_to_client(
      action: :connected,
      connection_id: 'connection-id',
      connection_key: 'connection-key',
      connection_details: {
        connection_key: 'connection-key',
        max_idle_interval: 15_000,
        connection_state_ttl: 120_000
      }
    )
  end

  # UTS: realtime/unit/RTL23/name-attribute-0
  it 'RTL23 - RealtimeChannel name attribute' do
    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)

    channel = client.channels.get('my-channel')
    expect(channel.name).to eq('my-channel')

    # Also works with special characters
    channel2 = client.channels.get('namespace:channel-name')
    expect(channel2.name).to eq('namespace:channel-name')
    close_client(client)
  end

  # UTS: realtime/unit/RTL24/error-reason-channel-error-0
  it 'RTL24 - errorReason set on channel error' do
    channel_name = "test-RTL24-error-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { connected_with_connection_key(conn) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name, flags: 0) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Verify errorReason is initially null
    expect(channel.error_reason).to be_nil

    # Send an ERROR ProtocolMessage for this channel
    mock_ws.send_to_client(
      action: :error,
      channel: channel_name,
      error: { message: 'Channel error occurred', code: 90_001, status_code: 500 }
    )

    await_state(channel, :failed)

    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(90_001)
    expect(channel.error_reason.status_code).to eq(500)
    expect(channel.error_reason.message).to eq('Channel error occurred')
    close_client(client)
  end

  # UTS: realtime/unit/RTL24/error-reason-attach-failure-1
  it 'RTL24 - errorReason set on attach failure' do
    channel_name = "test-RTL24-attach-fail-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { connected_with_connection_key(conn) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Reject attach with DETACHED + error
          mock_ws.send_to_client(
            action: :detached,
            channel: channel_name,
            error: { message: 'Permission denied', code: 40_160, status_code: 401 }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Attach should fail
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException)

    # errorReason is set from the DETACHED response error
    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(40_160)
    expect(channel.error_reason.status_code).to eq(401)
    close_client(client)
  end

  # UTS: realtime/unit/RTL4c/error-cleared-on-attach-0
  it 'RTL4c/RTL24 - errorReason cleared on successful attach' do
    channel_name = "test-RTL24-clear-attach-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { connected_with_connection_key(conn) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          if attach_count == 1
            # First attach: reject
            mock_ws.send_to_client(
              action: :detached,
              channel: channel_name,
              error: { message: 'Temporary error', code: 50_000, status_code: 500 }
            )
          else
            # Subsequent attaches: succeed
            mock_ws.send_to_client(action: :attached, channel: channel_name, flags: 0)
          end
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # First attach fails — errorReason set
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException)
    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(50_000)

    # Second attach succeeds — errorReason cleared
    channel.attach

    expect(channel.state).to eq(:attached)
    expect(channel.error_reason).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTL4c/error-cleared-preserved-detach-1
  it 'RTL4c/RTL24 - errorReason cleared on successful attach, preserved through detach' do
    channel_name = "test-RTL24-clear-detach-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { connected_with_connection_key(conn) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name, flags: 0) if msg.action == :attach
        mock_ws.send_to_client(action: :detached, channel: channel_name) if msg.action == :detach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Send ERROR — channel transitions to FAILED, errorReason is set (RTL14)
    mock_ws.send_to_client(
      action: :error,
      channel: channel_name,
      error: { message: 'Channel error', code: 90_002, status_code: 500 }
    )

    await_state(channel, :failed)

    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(90_002)

    # Reattach — errorReason cleared on successful attach
    channel.attach
    expect(channel.error_reason).to be_nil

    # Now detach — errorReason stays null
    channel.detach

    expect(channel.state).to eq(:detached)
    expect(channel.error_reason).to be_nil
    close_client(client)
  end
end
