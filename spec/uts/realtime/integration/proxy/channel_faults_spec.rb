# frozen_string_literal: true

# Derived from uts/realtime/integration/proxy/channel_faults.md in ably/specification.
#
# Spec points: RTL4f, RTL5f, RTL13a, RTL14, RTL12, RTL3d

require 'uts/uts_helper'

# Proxy integration tests run through ably/uts-proxy (spec/uts/helpers/proxy.rb). The
# client authenticates with a JWT the test signs (jwt_auth_callback), as the
# specification asks, and uses JSON so the proxy can read its frames. The specification's
# AFTER EACH cleanup is the harness's: every client is closed, then every session.
RSpec.describe 'UTS realtime/integration/proxy/channel_faults' do
  # The specification's log.filter(e => e.type == "ws_frame" AND e.direction ==
  # "client_to_server" AND e.message.action == action AND e.message.channel == channel).
  def frames_to_server(log, action, channel)
    log.select do |event|
      event['type'] == 'ws_frame' && event['direction'] == 'client_to_server' &&
        event.dig('message', 'action') == action && event.dig('message', 'channel') == channel
    end
  end

  # UTS: realtime/proxy/RTL4f/attach-timeout-suppressed-0
  it "RTL4f - Attach timeout (server doesn't respond)" do
    channel_name = "test-RTL4f-#{random_id}"

    # Create proxy session that suppresses ATTACH messages for our channel
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'ws_frame_to_server', 'action' => 'ATTACH', 'channel' => channel_name },
        'action' => { 'type' => 'suppress' },
        'comment' => 'RTL4f: Suppress ATTACH so server never responds'
      }]
    )

    # NOTE: ably-ruby's realtime_request_timeout is in seconds.
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback, realtime_request_timeout: 3)

    channel = client.channels.get(channel_name)

    # Record channel state changes for sequence verification
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change.current }

    # Connect through proxy -- connection itself is not faulted
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    # Start attach -- proxy will suppress the ATTACH, so server never responds
    attach_future = in_background { channel.attach }

    # Channel should enter ATTACHING immediately
    await_state(channel, :attaching, timeout: 5)

    # Wait for the channel to transition to SUSPENDED after realtimeRequestTimeout
    await_state(channel, :suspended, timeout: 15)

    # The attach() call should have failed with a timeout error
    error = nil
    expect { attach_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) { |raised| error = raised }

    # Channel transitioned to SUSPENDED
    expect(channel.state).to eq(:suspended)

    # Error indicates timeout
    expect(error).not_to be_nil

    # State sequence: ATTACHING -> SUSPENDED
    expect(channel_state_changes).to contain_in_order(:attaching, :suspended)

    # Connection remains CONNECTED (attach timeout is channel-scoped)
    expect(client.connection.state).to eq(:connected)

    # Proxy log confirms the ATTACH frames were received but suppressed
    # Note: The proxy logs frames before applying rules, so suppressed frames still
    # appear in the log with `ruleMatched` set.
    log = session.get_log
    attach_frames = frames_to_server(log, 10, channel_name)
    expect(attach_frames.length).to be >= 1
    # All ATTACH frames were caught by the suppress rule
    attach_frames.each do |frame|
      expect(frame['ruleMatched']).not_to be_nil
    end
  end

  # UTS: realtime/proxy/RTL14/error-on-attach-0
  it 'RTL14 - Server responds with ERROR to ATTACH' do
    channel_name = "test-RTL14-error-on-attach-#{random_id}"

    # Create proxy session that replaces ATTACHED with channel ERROR
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'ws_frame_to_client', 'action' => 'ATTACHED', 'channel' => channel_name },
        'action' => {
          'type' => 'replace',
          'message' => {
            'action' => 9,
            'channel' => channel_name,
            'error' => { 'code' => 40_160, 'statusCode' => 403, 'message' => 'Not permitted' }
          }
        },
        'times' => 1,
        'comment' => 'RTL14: Replace ATTACHED with channel ERROR'
      }]
    )

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    channel = client.channels.get(channel_name)

    # Record channel state changes for sequence verification
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change.current }

    # Connect through proxy
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    # Attach -- proxy replaces ATTACHED with ERROR
    error = nil
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException) { |raised| error = raised }

    # Channel should be in FAILED state
    await_state(channel, :failed, timeout: 10)

    # Channel transitioned to FAILED
    expect(channel.state).to eq(:failed)

    # Error reason matches the injected error
    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(40_160)
    expect(channel.error_reason.status_code).to eq(403)

    # The error returned from attach() matches
    expect(error).not_to be_nil
    expect(error.code).to eq(40_160)

    # State sequence: ATTACHING -> FAILED
    expect(channel_state_changes).to contain_in_order(:attaching, :failed)

    # Connection remains CONNECTED (channel error does not affect connection)
    expect(client.connection.state).to eq(:connected)
  end

  # UTS: realtime/proxy/RTL5f/detach-timeout-suppressed-0
  it "RTL5f - Detach timeout (server doesn't respond)" do
    channel_name = "test-RTL5f-#{random_id}"

    # Phase 1: Create proxy session with NO fault rules (clean passthrough)
    session = create_proxy_session(rules: [])

    # NOTE: ably-ruby's realtime_request_timeout is in seconds.
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback, realtime_request_timeout: 3)

    channel = client.channels.get(channel_name)

    # Record channel state changes for sequence verification
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change.current }

    # Phase 1: Connect and attach normally through proxy
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    channel.attach
    expect(channel.state).to eq(:attached)

    # Clear state change history from the attach phase. The attach's listeners run on the
    # dispatch thread: let them finish first.
    process_pending_events
    channel_state_changes.clear

    # Phase 2: Add rule to suppress DETACH messages
    session.add_rules([{
      'match' => { 'type' => 'ws_frame_to_server', 'action' => 'DETACH', 'channel' => channel_name },
      'action' => { 'type' => 'suppress' },
      'comment' => 'RTL5f: Suppress DETACH so server never responds'
    }], position: 'prepend')

    # Phase 3: Try to detach -- proxy suppresses DETACH, so server never sends DETACHED
    detach_future = in_background { channel.detach }

    # Channel should enter DETACHING
    await_state(channel, :detaching, timeout: 5)

    # Wait for the channel to revert to ATTACHED after realtimeRequestTimeout
    await_state(channel, :attached, timeout: 15)

    # The detach() call should have failed with a timeout error
    error = nil
    expect { detach_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) { |raised| error = raised }

    # Channel reverted to ATTACHED (previous state)
    expect(channel.state).to eq(:attached)

    # Error indicates timeout
    expect(error).not_to be_nil

    # State sequence: DETACHING -> ATTACHED (revert)
    expect(channel_state_changes).to contain_in_order(:detaching, :attached)

    # Connection remains CONNECTED
    expect(client.connection.state).to eq(:connected)
  end

  # UTS: realtime/proxy/RTL13a/unsolicited-detach-reattach-0
  it 'RTL13a - Server sends unsolicited DETACHED, channel re-attaches' do
    channel_name = "test-RTL13a-#{random_id}"

    # Create proxy session with clean passthrough (no fault rules initially)
    session = create_proxy_session(rules: [])

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    channel = client.channels.get(channel_name)

    # Connect and attach normally through proxy
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    channel.attach
    expect(channel.state).to eq(:attached)

    # Record channel state changes from this point
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change.current }

    # Inject an unsolicited DETACHED message with error via imperative action
    session.trigger_action(
      'type' => 'inject_to_client',
      'message' => {
        'action' => 13,
        'channel' => channel_name,
        'error' => { 'code' => 90_198, 'statusCode' => 500, 'message' => 'Channel detached by server' }
      }
    )

    # Channel should transition ATTACHING (reattach) -> ATTACHED (reattach succeeds).
    # NOTE: the channel is ATTACHED before the injected DETACHED arrives as well, so the
    # wait is for the recorded ATTACHED that follows the reattach, not the current state.
    await_condition('the channel to reattach', timeout: 15) do
      contain_in_order(:attaching, :attached).matches?(channel_state_changes)
    end
    await_state(channel, :attached, timeout: 15)

    # Channel re-attached successfully
    expect(channel.state).to eq(:attached)

    # State sequence: ATTACHING (with error from DETACHED) -> ATTACHED
    expect(channel_state_changes).to contain_in_order(:attaching, :attached)

    # Connection remains CONNECTED throughout
    expect(client.connection.state).to eq(:connected)

    # Proxy log shows the re-attach ATTACH message from the client
    log = session.get_log
    attach_frames = frames_to_server(log, 10, channel_name)
    # At least 2 ATTACH frames: initial attach + reattach after injected DETACHED
    expect(attach_frames.length).to be >= 2
  end

  # UTS: realtime/proxy/RTL14/channel-error-goes-failed-1
  it 'RTL14 - Server sends channel ERROR, channel goes FAILED' do
    channel_name = "test-RTL14-#{random_id}"

    # Create proxy session with clean passthrough
    session = create_proxy_session(rules: [])

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    channel = client.channels.get(channel_name)

    # Connect and attach normally through proxy
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    channel.attach
    expect(channel.state).to eq(:attached)

    # Record channel state changes from this point
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change.current }

    # Inject a channel-scoped ERROR message via imperative action
    session.trigger_action(
      'type' => 'inject_to_client',
      'message' => {
        'action' => 9,
        'channel' => channel_name,
        'error' => { 'code' => 40_160, 'statusCode' => 403, 'message' => 'Not permitted' }
      }
    )

    # Channel should transition to FAILED
    await_state(channel, :failed, timeout: 10)

    # Channel transitioned to FAILED
    expect(channel.state).to eq(:failed)

    # errorReason is set from the injected ERROR
    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(40_160)
    expect(channel.error_reason.status_code).to eq(403)
    expect(channel.error_reason.message).to include('Not permitted')

    # State change event shows ATTACHED -> FAILED
    expect(channel_state_changes).to contain_in_order(:failed)
    expect(channel_state_changes.length).to eq(1)

    # Connection remains CONNECTED (channel-scoped ERROR does not close connection)
    expect(client.connection.state).to eq(:connected)
  end

  # UTS: realtime/proxy/RTL12/attached-non-resumed-update-0
  it 'RTL12 - ATTACHED with resumed=false on already-attached channel' do
    channel_name = "test-RTL12-#{random_id}"

    # Create proxy session with clean passthrough
    session = create_proxy_session(rules: [])

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    channel = client.channels.get(channel_name)

    # Connect and attach normally through proxy
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    channel.attach
    expect(channel.state).to eq(:attached)

    # Listen for both 'update' and 'attached' events
    update_events = []
    attached_events = []
    channel.on(:update) { |change| update_events << change }
    channel.on(:attached) { |change| attached_events << change }

    # Inject an ATTACHED message with resumed=false and an error via imperative action
    session.trigger_action(
      'type' => 'inject_to_client',
      'message' => {
        'action' => 11,
        'channel' => channel_name,
        'flags' => 0,
        'error' => { 'code' => 91_001, 'statusCode' => 500, 'message' => 'Continuity lost' }
      }
    )

    # Wait for the update event to be emitted
    poll_until('an UPDATE event', timeout: 10) { update_events.length >= 1 }

    # Channel emitted an UPDATE event
    expect(update_events.length).to eq(1)

    # The ChannelStateChange has correct fields
    expect(update_events[0].current).to eq(:attached)
    expect(update_events[0].previous).to eq(:attached)
    expect(update_events[0].resumed).to be(false)
    expect(update_events[0].reason).not_to be_nil
    expect(update_events[0].reason.code).to eq(91_001)
    expect(update_events[0].reason.status_code).to eq(500)
    expect(update_events[0].reason.message).to include('Continuity lost')

    # No 'attached' event was emitted (RTL2g)
    expect(attached_events.length).to eq(0)

    # Channel state remains ATTACHED
    expect(channel.state).to eq(:attached)

    # Connection remains CONNECTED
    expect(client.connection.state).to eq(:connected)
  end

  # UTS: realtime/proxy/RTL3d/channels-reattach-on-reconnect-0
  it 'RTL3d - Channels reattach after connection recovery' do
    channel_a_name = "test-RTL3d-a-#{random_id}"
    channel_b_name = "test-RTL3d-b-#{random_id}"

    # Create proxy session with clean passthrough
    session = create_proxy_session(rules: [])

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    channel_a = client.channels.get(channel_a_name)
    channel_b = client.channels.get(channel_b_name)

    # Connect and attach both channels normally through proxy
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    channel_a.attach
    channel_b.attach
    expect(channel_a.state).to eq(:attached)
    expect(channel_b.state).to eq(:attached)

    # Record channel state changes from this point
    channel_a_state_changes = []
    channel_b_state_changes = []
    channel_a.on { |change| channel_a_state_changes << change.current }
    channel_b.on { |change| channel_b_state_changes << change.current }

    # NOTE: the client leaves DISCONNECTED at once to reconnect (RTN15a), so the wait for
    # it is on the recorded connection state changes rather than the current state.
    connection_state_changes = record_state_changes(client.connection)

    # Trigger disconnect via imperative action (close the WebSocket)
    session.trigger_action('type' => 'close')

    # Wait for connection to reach DISCONNECTED
    await_state_change(connection_state_changes, :disconnected, timeout: 10)

    # Wait for connection to recover to CONNECTED
    await_state(client.connection, :connected, timeout: 30)

    # Wait for both channels to re-attach
    await_state(channel_a, :attached, timeout: 15)
    await_state(channel_b, :attached, timeout: 15)

    # Both channels end in ATTACHED state
    expect(channel_a.state).to eq(:attached)
    expect(channel_b.state).to eq(:attached)

    # Both channels transitioned through ATTACHING -> ATTACHED after reconnection
    expect(channel_a_state_changes).to contain_in_order(:attaching, :attached)
    expect(channel_b_state_changes).to contain_in_order(:attaching, :attached)

    # Connection is CONNECTED
    expect(client.connection.state).to eq(:connected)

    # Proxy log shows ATTACH messages for both channels on the second WS connection
    log = session.get_log
    attach_frames_a = frames_to_server(log, 10, channel_a_name)
    attach_frames_b = frames_to_server(log, 10, channel_b_name)
    # At least 2 ATTACH frames each: initial attach + reattach after reconnection
    expect(attach_frames_a.length).to be >= 2
    expect(attach_frames_b.length).to be >= 2
  end
end
