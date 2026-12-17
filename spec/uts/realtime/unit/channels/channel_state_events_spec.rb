# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_state_events.md in ably/specification.
#
# Spec points: RTL2, RTL2a, RTL2b, RTL2d, RTL2g, RTL2i, TH1, TH2, TH3, TH5, TH6, RTL24, RTL4c
#
# Listeners run on the client's dispatch thread. Each test lets the callbacks for an
# attach run (process_pending_events) before it starts recording, and before it reads
# what a listener recorded.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_state_events' do
  # UTS: realtime/unit/RTL2b/channel-state-attribute-0
  it 'RTL2b - Channel state attribute' do
    channel_name = "test-RTL2b-#{random_id}"

    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    expect(channel.state).to be_a(Ably::PubSub::Realtime::Channel::STATE)
    expect(channel.state).to eq(:initialized)
    close_client(client)
  end

  # UTS: realtime/unit/RTL2b/initial-state-initialized-1
  it 'RTL2b - Channel initial state is initialized' do
    channel_name = "test-RTL2b-init-#{random_id}"

    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)

    channel = client.channels.get(channel_name)

    expect(channel.state).to eq(:initialized)
    close_client(client)
  end

  # UTS: realtime/unit/RTL2a/state-change-events-emitted-0
  it 'RTL2a - State change events emitted for every state change' do
    channel_name = "test-RTL2a-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    state_changes = []
    channel.on { |change| state_changes << change }

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Trigger attach - should emit attaching then attached
    mock_ws.on_message_from_client = lambda do |msg|
      mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
    end

    channel.attach
    process_pending_events

    # Should have emitted attaching and attached state changes
    expect(state_changes.length).to be >= 2
    expect(state_changes[0].current).to eq(:attaching)
    expect(state_changes[0].previous).to eq(:initialized)
    expect(state_changes[1].current).to eq(:attached)
    expect(state_changes[1].previous).to eq(:attaching)
    close_client(client)
  end

  # UTS: realtime/unit/RTL2d/state-change-object-structure-0
  it 'RTL2d, TH1, TH2, TH5 - ChannelStateChange object structure' do
    channel_name = "test-RTL2d-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    captured_change = nil
    channel.on do |change|
      captured_change = change if change.current == :attaching
    end

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    process_pending_events

    expect(captured_change).not_to be_nil
    expect(captured_change).to be_a(Ably::Models::ChannelStateChange)
    expect(captured_change.current).to eq(:attaching)
    expect(captured_change.previous).to eq(:initialized)
    expect(captured_change.event).to eq(:attaching)
    close_client(client)
  end

  # UTS: realtime/unit/RTL2d/state-change-error-reason-1
  it 'RTL2d, TH3 - ChannelStateChange includes error reason when applicable' do
    channel_name = "test-RTL2d-error-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Server rejects attachment with error
          mock_ws.send_to_client(
            action: :error,
            channel: channel_name,
            error: { code: 40_160, status_code: 401, message: 'Channel denied' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    captured_change = nil
    channel.on(:failed) { |change| captured_change = change }

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException)
    process_pending_events

    expect(captured_change).not_to be_nil
    expect(captured_change.current).to eq(:failed)
    expect(captured_change.reason).not_to be_nil
    expect(captured_change.reason.code).to eq(40_160)
    expect(captured_change.reason.message).to eq('Channel denied')
    close_client(client)
  end

  # UTS: realtime/unit/RTL2/filtered-event-subscription-0
  it 'RTL2 - Filtered event subscription' do
    channel_name = "test-RTL2-filtered-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    attached_events = []
    channel.on(:attached) { |change| attached_events << change }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    process_pending_events

    # Should only receive attached event, not attaching
    expect(attached_events.length).to eq(1)
    expect(attached_events[0].current).to eq(:attached)
    expect(attached_events[0].event).to eq(:attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL2g/update-event-condition-change-0
  it 'RTL2g - UPDATE event for condition changes without state change' do
    channel_name = "test-RTL2g-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    update_events = []
    channel.on(:update) { |change| update_events << change }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Server sends another ATTACHED message without RESUMED flag
    # (e.g., loss of message continuity after transport resume)
    # Per RTL12, this should trigger UPDATE because resumed=false
    mock_ws.send_to_client(
      action: :attached,
      channel: channel_name
      # No RESUMED flag — indicates loss of continuity
    )

    # Wait for the event to be processed
    process_pending_events

    expect(channel.state).to eq(:attached) # State unchanged
    expect(update_events.length).to eq(1)
    expect(update_events[0].event).to eq(:update)
    expect(update_events[0].current).to eq(:attached)
    expect(update_events[0].previous).to eq(:attached)
    expect(update_events[0].resumed).to be(false)
    close_client(client)
  end

  # UTS: realtime/unit/RTL2g/no-duplicate-state-events-1
  it 'RTL2g - No duplicate state events' do
    channel_name = "test-RTL2g-nodup-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    all_events = []
    channel.on { |change| all_events << change }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    process_pending_events

    # NOTE: the specification records initial_count but never asserts on it.
    _initial_count = all_events.length

    # Server sends another ATTACHED message (no RESUMED flag)
    # Per RTL12, this triggers UPDATE (not a duplicate state event)
    mock_ws.send_to_client(action: :attached, channel: channel_name)

    process_pending_events

    # Should have received UPDATE event, not another ATTACHED state event
    # Count all events where current == attached AND event == attached (state event)
    attached_state_events = all_events.select { |e| e.current == :attached && e.event == :attached }
    expect(attached_state_events.length).to eq(1) # Only the original attach
    close_client(client)
  end

  # UTS: realtime/unit/RTL2i/has-backlog-flag-true-0
  it 'RTL2i, TH6 - hasBacklog flag in ChannelStateChange' do
    channel_name = "test-RTL2i-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: 2 # HAS_BACKLOG (TR3b)
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    captured_change = nil
    channel.on(:attached) { |change| captured_change = change }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    process_pending_events

    # NOTE: RTL2i makes hasBacklog optional. This assumes ably-ruby 3.0 exposes it as
    # ChannelStateChange#has_backlog?; if it doesn't, this test and
    # has-backlog-flag-false-1 are not applicable.
    expect(captured_change).not_to be_nil
    expect(captured_change.has_backlog?).to be(true)
    close_client(client)
  end

  # UTS: realtime/unit/RTL2i/has-backlog-flag-false-1
  it 'RTL2i - hasBacklog false when flag not present' do
    channel_name = "test-RTL2i-false-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: channel_name
            # No HAS_BACKLOG flag
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    captured_change = nil
    channel.on(:attached) { |change| captured_change = change }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    process_pending_events

    # NOTE: see has-backlog-flag-true-0 on has_backlog?.
    expect(captured_change).not_to be_nil
    expect(captured_change.has_backlog?).to be(false).or be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTL2d/resumed-flag-propagated-2
  it 'RTL2d - resumed flag in ChannelStateChange' do
    channel_name = "test-RTL2d-resumed-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: 4 # RESUMED (TR3c)
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    captured_change = nil
    channel.on(:attached) { |change| captured_change = change }

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    process_pending_events

    expect(captured_change).not_to be_nil
    expect(captured_change.resumed).to be(true)
    close_client(client)
  end

  # UTS: realtime/unit/RTL24/error-reason-populated-0
  it 'RTL24 - Channel errorReason attribute' do
    channel_name = "test-errorReason-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :error,
            channel: channel_name,
            error: { code: 40_160, status_code: 401, message: 'Not authorized' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException)

    expect(channel.state).to eq(:failed)
    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(40_160)
    expect(channel.error_reason.message).to eq('Not authorized')
    close_client(client)
  end

  # UTS: realtime/unit/RTL4c/error-reason-cleared-attach-0
  it 'RTL4c - errorReason cleared on successful attach' do
    channel_name = "test-errorReason-clear-#{random_id}"
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          if attach_count == 1
            # First attach fails
            mock_ws.send_to_client(action: :error, channel: channel_name, error: { code: 40_160, message: 'Denied' })
          else
            # Second attach succeeds
            mock_ws.send_to_client(action: :attached, channel: channel_name)
          end
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # First attach fails
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException)
    expect(channel.state).to eq(:failed)
    expect(channel.error_reason).not_to be_nil

    # Second attach succeeds
    channel.attach

    expect(channel.state).to eq(:attached)
    expect(channel.error_reason).to be_nil
    close_client(client)
  end
end
