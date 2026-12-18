# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_when_state_test.md in ably/specification.
#
# Spec points: RTL25, RTL25a, RTL25b
#
# The specification's whenState returns a promise. The 3.0 API proposal drops 2.x's
# once_or_if and has no future type, so whenState is translated as
# channel.when_state(state) { |change| ... }: it calls the block with nil if the channel
# is already in the state (RTL25a), and otherwise once, with the ChannelStateChange,
# when the channel reaches it (RTL25b). AWAIT on the promise becomes an
# await_condition on what the block recorded. The shape of this API is still to be
# decided.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_when_state' do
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

  # UTS: realtime/unit/RTL25a/resolves-immediately-current-0
  it 'RTL25a - whenState resolves immediately if already in state' do
    channel_name = "test-RTL25a-immediate-#{random_id}"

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

    # Channel is now ATTACHED — call whenState for current state
    resolved = false
    result = :not_set
    channel.when_state(:attached) do |change|
      result = change
      resolved = true
    end
    await_condition('when_state to call back') { resolved }

    # whenState resolved immediately with null (already in target state)
    expect(result).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTL25b/waits-for-state-change-0
  it 'RTL25b - whenState waits for state if not already in it' do
    channel_name = "test-RTL25b-deferred-#{random_id}"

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

    # Channel is in INITIALIZED state — start waiting for ATTACHED
    resolved = false
    result = nil
    channel.when_state(:attached) do |change|
      result = change
      resolved = true
    end

    # Attach the channel (this triggers the state transition)
    channel.attach

    # Now await the whenState result
    await_condition('when_state to call back') { resolved }

    # whenState resolved with a ChannelStateChange object (not null)
    expect(result).not_to be_nil
    expect(result.current).to eq(:attached)
    expect(result.previous).to eq(:initialized).or eq(:attaching)
    close_client(client)
  end

  # UTS: realtime/unit/RTL25b/fires-once-only-1
  it 'RTL25b - whenState only fires once' do
    channel_name = "test-RTL25b-once-#{random_id}"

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

    # Register a side-effect counter via a listener wrapping whenState
    attach_count = 0
    channel.once(:attached) { attach_count += 1 }

    # Also start a whenState that we'll use to verify one-shot behavior
    resolved = false
    result = nil
    channel.when_state(:attached) do |change|
      result = change
      resolved = true
    end

    # First attach
    channel.attach
    await_condition('when_state to call back') { resolved }
    expect(result).not_to be_nil
    expect(attach_count).to eq(1)

    # Detach
    channel.detach

    # Second attach — a new whenState should be needed; the old one is consumed
    channel.attach
    # NOTE: the specification waits 50ms of real time. Processing pending events is
    # enough: any listener the second attach would call has run once it returns.
    process_pending_events

    # The once listener only fired once (confirming one-shot semantics)
    expect(attach_count).to eq(1)
    close_client(client)
  end

  # UTS: realtime/unit/RTL25a/past-state-does-not-resolve-1
  it 'RTL25a - whenState for past state does not fire' do
    channel_name = "test-RTL25a-past-#{random_id}"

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

    # Attach — channel passes through ATTACHING to reach ATTACHED
    channel.attach
    expect(channel.state).to eq(:attached)
    # Let the attach's own callbacks run before whenState is called.
    process_pending_events

    # Now call whenState for ATTACHING — a past state, not the current one
    resolved = false

    # Start whenState but do NOT await — check that it does not resolve
    channel.when_state(:attaching) { resolved = true }

    # NOTE: the specification waits 200ms of real time to see if it resolves.
    # Processing pending events is enough: a call for the current state would have run.
    process_pending_events

    # whenState should NOT have resolved (we're not in ATTACHING state anymore)
    expect(resolved).to be(false)
    close_client(client)
  end
end
