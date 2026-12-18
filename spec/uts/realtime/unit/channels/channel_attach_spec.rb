# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_attach.md in ably/specification.
#
# Spec points: RTL4, RTL4a, RTL4b, RTL4c, RTL4c1, RTL4f, RTL4g, RTL4h, RTL4i, RTL4j, RTL4k,
# RTL4l, RTL4m, RTL4m1
#
# A call the specification starts without awaiting runs in_background. Where the next
# step depends on that call having been made (the test answers it, or advances time
# past its timeout) and the specification has no AWAIT_STATE in between, the test first
# waits for the client to send the call's protocol message (await_sent) or, when the
# call sends none yet, for the call to block (await_blocked).

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_attach' do
  # Waits until the client has sent a protocol message with +action+ for +channel_name+.
  def await_sent(mock_ws, action, channel_name)
    await_condition("#{action} for #{channel_name}") do
      mock_ws.messages_from_client.any? { |m| m.action == action && m.channel == channel_name }
    end
  end

  # UTS: realtime/unit/RTL4a/already-attached-noop-0
  it 'RTL4a - Attach when already attached is no-op' do
    channel_name = "test-RTL4a-#{random_id}"
    attach_message_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_message_count += 1
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # First attach
    channel.attach
    expect(channel.state).to eq(:attached)
    expect(attach_message_count).to eq(1)

    # Second attach - should be no-op
    channel.attach

    expect(channel.state).to eq(:attached)
    # NOTE: processing pending events makes sure an ATTACH the second call wrongly sent
    # would have reached the mock before the count is read.
    process_pending_events
    expect(attach_message_count).to eq(1) # No additional ATTACH message sent
    close_client(client)
  end

  # UTS: realtime/unit/RTL4h/attach-while-attaching-0
  it 'RTL4h - Attach while attaching waits for completion' do
    channel_name = "test-RTL4h-#{random_id}"
    attach_message_count = 0
    # NOTE: the specification declares attach_responses_sent but never uses it.

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        # Delay response to allow second attach call
        attach_message_count += 1 if msg.action == :attach
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start first attach (don't await)
    attach_future1 = in_background { channel.attach }

    # Wait for channel to enter attaching state
    await_state(channel, :attaching)

    # Start second attach while first is pending
    attach_future2 = in_background { channel.attach }
    await_blocked(attach_future2)

    # Now send the ATTACHED response
    mock_ws.send_to_client(action: :attached, channel: channel_name)

    # Both should complete
    attach_future1.value
    attach_future2.value

    expect(channel.state).to eq(:attached)
    expect(attach_message_count).to eq(1) # Only one ATTACH message sent
    close_client(client)
  end

  # UTS: realtime/unit/RTL4h/attach-while-detaching-1
  it 'RTL4h - Attach while detaching waits then attaches' do
    channel_name = "test-RTL4h-detaching-#{random_id}"
    messages_from_client = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        messages_from_client << msg
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :detach
          # Delay DETACHED response
          nil
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Attach first
    channel.attach
    expect(channel.state).to eq(:attached)

    # Start detach (don't await)
    detach_future = in_background { channel.detach }
    await_state(channel, :detaching)

    # Start attach while detaching
    attach_future = in_background { channel.attach }
    await_blocked(attach_future)

    # Send DETACHED response
    mock_ws.send_to_client(action: :detached, channel: channel_name)

    # Wait for detach to complete
    detach_future.value

    # Now ATTACH should be sent and we wait for it
    attach_future.value

    expect(channel.state).to eq(:attached)
    # Should have: ATTACH, DETACH, ATTACH
    attach_messages = messages_from_client.select { |m| m.action == :attach }
    expect(attach_messages.length).to eq(2)
    close_client(client)
  end

  # UTS: realtime/unit/RTL4g/attach-from-failed-0
  it 'RTL4g - Attach from failed state proceeds with attach' do
    channel_name = "test-RTL4g-#{random_id}"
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

    # Second attach from failed state
    channel.attach

    expect(channel.state).to eq(:attached)
    # RTL4c: successful attach clears errorReason
    expect(channel.error_reason).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTL4c/clears-error-reason-0
  it 'RTL4c - Successful attach clears errorReason' do
    channel_name = "test-RTL4c-error-clear-#{random_id}"

    enable_fake_timers

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: msg.channel) if msg.action == :attach
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      fallback_hosts: [],
      suspended_retry_timeout: 2
    )
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach
    expect(channel.state).to eq(:attached)

    # Simulate disconnect — push connection through to SUSPENDED
    mock_ws.on_connection_attempt = ->(conn) { conn.respond_with_refused }
    mock_ws.active_connection.simulate_disconnect

    30.times do
      advance_time(5000)
      break if client.connection.state == :suspended
    end

    await_state(client.connection, :suspended)
    expect(channel.state).to eq(:suspended)

    # Channel should have errorReason set from the connection failure
    expect(channel.error_reason).not_to be_nil

    # Allow reconnection to succeed
    mock_ws.on_connection_attempt = ->(conn) { conn.respond_with_success(connected_message) }

    10.times do
      advance_time(2500)
      break if client.connection.state == :connected
    end

    await_state(client.connection, :connected)
    await_state(channel, :attached)

    # errorReason cleared by the successful attach (RTL4c)
    expect(channel.state).to eq(:attached)
    expect(channel.error_reason).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTL4b/fails-connection-closed-0
  it 'RTL4b - Attach fails when connection is closed' do
    channel_name = "test-RTL4b-closed-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Close the connection
    # NOTE: nothing answers the client's CLOSE with CLOSED, so close returns only once
    # realtimeRequestTimeout (10 s by default, RTN12b) has run out.
    client.close
    expect(client.connection.state).to eq(:closed)

    # Try to attach
    error = nil
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(error.code).not_to be_nil
    expect(channel.state).not_to eq(:attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL4b/fails-connection-failed-1
  it 'RTL4b - Attach fails when connection is failed' do
    channel_name = "test-RTL4b-failed-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
        # Server sends fatal error
        mock_ws.send_to_client_and_close(action: :error, error: { code: 80_000, message: 'Fatal error' })
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :failed)

    # Try to attach
    error = nil
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(error).not_to be_nil
    expect(channel.state).not_to eq(:attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL4b/fails-connection-suspended-2
  it 'RTL4b - Attach fails when connection is suspended' do
    channel_name = "test-RTL4b-suspended-#{random_id}"

    enable_fake_timers

    # Mock that refuses all connections to trigger suspended state
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_refused }
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      disconnected_retry_timeout: 1
    )
    channel = client.channels.get(channel_name)

    in_background { client.connect }

    # Advance time past the default connectionStateTtl (DF1a: 120 s)
    # until the connection enters SUSPENDED
    15.times do
      advance_time(10_000)
      break if client.connection.state == :suspended
    end

    await_state(client.connection, :suspended)

    # Try to attach
    error = nil
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(error).not_to be_nil
    expect(channel.state).not_to eq(:attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTL4i/queued-while-connecting-0
  it 'RTL4i - Attach queued when connection is connecting' do
    channel_name = "test-RTL4i-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |_conn|
        # Delay connection response
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    # Start connecting but don't complete
    in_background { client.connect }
    await_state(client.connection, :connecting)

    # Start attach while connection is still connecting
    in_background { channel.attach }

    # Channel should immediately enter attaching
    await_state(channel, :attaching)

    expect(channel.state).to eq(:attaching)
    # Attach message not yet sent (connection not ready)
    close_client(client)
  end

  # UTS: realtime/unit/RTL4i/completes-on-connected-1
  it 'RTL4i - Attach completes when connection becomes connected' do
    channel_name = "test-RTL4i-connected-#{random_id}"
    attach_message_received = false

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |_conn|
        # Delay connection response
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_message_received = true
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    # Start connecting
    in_background { client.connect }
    await_state(client.connection, :connecting)

    # Start attach while connecting
    attach_future = in_background { channel.attach }
    await_state(channel, :attaching)
    expect(attach_message_received).to be(false)

    # Complete connection
    pending_conn = mock_ws.await_connection_attempt
    pending_conn.respond_with_success(connected_message)

    # Wait for attach to complete
    attach_future.value

    expect(channel.state).to eq(:attached)
    expect(attach_message_received).to be(true)
    close_client(client)
  end

  # UTS: realtime/unit/RTL4c/sends-attach-message-1
  it 'RTL4c - Attach sends ATTACH message and transitions to attaching' do
    channel_name = "test-RTL4c-#{random_id}"
    captured_attach_message = nil

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          captured_attach_message = msg
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # NOTE: the listener reads channel.state on the dispatch thread, after the IO thread
    # may already have handled the mock's immediate ATTACHED. This passes only if
    # channel.state, read from a listener, is the state that listener's event reports.
    state_during_attach = nil
    channel.on(:attaching) { |_change| state_during_attach = channel.state }

    channel.attach
    process_pending_events

    expect(state_during_attach).to eq(:attaching)
    expect(channel.state).to eq(:attached)
    expect(captured_attach_message).not_to be_nil
    expect(captured_attach_message.action).to eq(:attach)
    expect(captured_attach_message.channel).to eq(channel_name)
    close_client(client)
  end

  # UTS: realtime/unit/RTL4c1/includes-channel-serial-0
  it 'RTL4c1 - ATTACH message includes channelSerial when available' do
    channel_name = "test-RTL4c1-#{random_id}"
    captured_attach_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          captured_attach_messages << msg
          mock_ws.send_to_client(action: :attached, channel: channel_name, channel_serial: 'serial-from-server-1')
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # First attach - no channelSerial yet
    channel.attach

    # Trigger reattach via setOptions (RTL16a) — does NOT go through DETACHED,
    # so channelSerial is preserved (RTL15b2 only clears on DETACHED/FAILED)
    channel.set_options(modes: [:subscribe])

    expect(captured_attach_messages.length).to eq(2)
    # First attach has no channelSerial (or null)
    expect(captured_attach_messages[0].channel_serial).to be_nil
    # Second attach (reattach via setOptions) includes channelSerial
    expect(captured_attach_messages[1].channel_serial).to eq('serial-from-server-1')
    close_client(client)
  end

  # UTS: realtime/unit/RTL4f/timeout-to-suspended-0
  it 'RTL4f - Attach times out and transitions to suspended' do
    channel_name = "test-RTL4f-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Don't respond - simulate timeout
          nil
        end
      end
    )

    # Use short timeout for testing
    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      realtime_request_timeout: 0.1 # 100ms timeout for testing
    )
    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    attach_future = in_background { channel.attach }
    await_sent(mock_ws, :attach, channel_name)

    # Advance time past timeout
    advance_time(150)

    error = nil
    expect { attach_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(channel.state).to eq(:suspended)
    expect(error).not_to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTL4k/includes-channel-params-0
  it 'RTL4k - ATTACH includes params from ChannelOptions' do
    channel_name = "test-RTL4k-#{random_id}"
    captured_attach_message = nil

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          captured_attach_message = msg
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    channel_options = { params: { 'rewind' => '1', 'delta' => 'vcdiff' } }
    channel = client.channels.get(channel_name, channel_options)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach

    expect(captured_attach_message).not_to be_nil
    expect(captured_attach_message.params).not_to be_nil
    expect(captured_attach_message.params['rewind']).to eq('1')
    expect(captured_attach_message.params['delta']).to eq('vcdiff')
    close_client(client)
  end

  # UTS: realtime/unit/RTL4l/modes-encoded-as-flags-0
  it 'RTL4l - ATTACH includes modes as flags' do
    channel_name = "test-RTL4l-#{random_id}"
    captured_attach_message = nil

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          captured_attach_message = msg
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    channel_options = { modes: %i[publish subscribe] }
    channel = client.channels.get(channel_name, channel_options)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach

    expect(captured_attach_message).not_to be_nil
    expect(captured_attach_message.flags).not_to be_nil
    # Flags should include PUBLISH (131072, TR3r bit 17) and SUBSCRIBE (262144, TR3s bit 18) bits
    expect(captured_attach_message.flags & 131_072).not_to eq(0) # PUBLISH bit set
    expect(captured_attach_message.flags & 262_144).not_to eq(0) # SUBSCRIBE bit set
    close_client(client)
  end

  # UTS: realtime/unit/RTL4m/modes-from-attached-0
  it 'RTL4m - Channel modes populated from ATTACHED response' do
    channel_name = "test-RTL4m-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: 393_216 # PUBLISH (131072, TR3r) + MESSAGE_SUBSCRIBE (262144, TR3u)
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel.attach

    expect(channel.modes).not_to be_nil
    expect(channel.modes).to include(:publish)
    expect(channel.modes).to include(:message_subscribe)
    close_client(client)
  end

  # UTS: realtime/unit/RTL4j/attach-resume-flag-not-set-0
  it 'RTL4j - ATTACH_RESUME flag no longer set' do
    channel_name = "test-RTL4j-#{random_id}"
    captured_attach_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          captured_attach_messages << msg
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # First attach - clean attach
    channel.attach

    # Reattach while still attached (via setOptions) — not a clean attach
    channel.set_options(params: { 'rewind' => '1' })

    expect(captured_attach_messages.length).to eq(2)
    # Neither ATTACH should have the ATTACH_RESUME flag set
    # NOTE: an ATTACH without flags reads nil, which counts as no flag set.
    expect(captured_attach_messages[0].flags.to_i & 32).to eq(0) # ATTACH_RESUME = 32
    expect(captured_attach_messages[1].flags.to_i & 32).to eq(0) # ATTACH_RESUME = 32
    close_client(client)
  end
end
