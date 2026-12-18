# frozen_string_literal: true

# Derived from uts/realtime/integration/proxy/connection_resume.md in ably/specification.
#
# Spec points: RTN14h, RTN15a, RTN15b, RTN15c6, RTN15c7, RTN15h1, RTN15h3, RTN15j, RTN16d,
# RTN16l, RTN19a, RTN19a2

require 'uts/uts_helper'

# Proxy integration tests run through ably/uts-proxy (spec/uts/helpers/proxy.rb). The
# client authenticates with a JWT the test signs (jwt_auth_callback), as the
# specification asks, and uses JSON so the proxy can read its frames. Each test's Cleanup
# section is followed; the harness also closes every client, then every session, when a
# test ends, which covers the specification's AFTER EACH.
#
# A DISCONNECTED the client passes straight through on its way back to CONNECTING (RTN15a,
# RTN15h3 reconnect at once) is awaited on the recorded state changes (await_state_change),
# since polling the state can miss it.
RSpec.describe 'UTS realtime/integration/proxy/connection_resume' do
  # The specification's indexOf(item, from): the index of the first +item+ in +list+ at or
  # after +from+, or -1.
  def index_of(list, item, from = 0)
    (from...list.length).find { |index| list[index] == item } || -1
  end

  def ws_connects(log)
    log.select { |event| event['type'] == 'ws_connect' }
  end

  # UTS: realtime/proxy/RTN15a/disconnect-triggers-resume-0
  it 'RTN15a - Unexpected disconnect triggers resume' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'delay_after_ws_connect', 'delayMs' => 1000 },
        'action' => { 'type' => 'close' },
        'times' => 1,
        'comment' => 'RTN15a: Close WebSocket after 1s to trigger unexpected disconnect'
      }]
    )

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    # Register state listener BEFORE connecting so we capture all state transitions
    state_changes = []
    client.connection.on { |change| state_changes << change.current }

    # Connect through proxy
    in_background { client.connect }

    # Wait for first connected (rule fires after 1s, then proxy closes connection)
    # SDK should reconnect and resume
    await_condition('a second CONNECTED', timeout: 30) do
      client.connection.state == :connected && state_changes.count { |state| state == :connected } >= 2
    end

    # State changes should include: connecting, connected, disconnected, connecting, connected
    disconnected_idx = index_of(state_changes, :disconnected)
    expect(disconnected_idx).to be >= 0

    # After the disconnected, there should be another connecting and connected
    post_disconnect_connecting_idx = index_of(state_changes, :connecting, disconnected_idx)
    expect(post_disconnect_connecting_idx).to be > disconnected_idx

    expect(state_changes).to contain_in_order(:disconnected, :connecting, :connected)

    # Verify resume was attempted via proxy log
    log = session.get_log
    connects = ws_connects(log)
    expect(connects.length).to be >= 2

    # Second WebSocket connection should include resume query parameter
    expect(connects[1]['queryParams']['resume']).not_to be_nil

    close_client(client, timeout: 10)
    session.close
  end

  # UTS: realtime/proxy/RTN15a/tcp-close-triggers-resume-1
  it 'RTN15a - Unexpected disconnect triggers resume (TCP close without close frame)' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'delay_after_ws_connect', 'delayMs' => 1000 },
        'action' => { 'type' => 'disconnect' },
        'times' => 1,
        'comment' => 'RTN15a: Close TCP (no close frame) after 1s to trigger unexpected disconnect'
      }]
    )

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    # Register state listener BEFORE connecting so we capture all state transitions
    state_changes = []
    client.connection.on { |change| state_changes << change.current }

    # Connect through proxy
    in_background { client.connect }

    # Wait for first connected (rule fires after 1s, then proxy closes connection)
    # SDK should reconnect and resume
    await_condition('a second CONNECTED', timeout: 30) do
      client.connection.state == :connected && state_changes.count { |state| state == :connected } >= 2
    end

    # State changes should include: connecting, connected, disconnected, connecting, connected
    disconnected_idx = index_of(state_changes, :disconnected)
    expect(disconnected_idx).to be >= 0

    # After the disconnected, there should be another connecting and connected
    post_disconnect_connecting_idx = index_of(state_changes, :connecting, disconnected_idx)
    expect(post_disconnect_connecting_idx).to be > disconnected_idx

    expect(state_changes).to contain_in_order(:disconnected, :connecting, :connected)

    # Verify resume was attempted via proxy log
    log = session.get_log
    connects = ws_connects(log)
    expect(connects.length).to be >= 2

    # Second WebSocket connection should include resume query parameter
    expect(connects[1]['queryParams']['resume']).not_to be_nil

    close_client(client, timeout: 10)
    session.close
  end

  # UTS: realtime/proxy/RTN15b/resume-preserves-connid-0
  it 'RTN15b, RTN15c6 - Resume preserves connectionId' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'delay_after_ws_connect', 'delayMs' => 1000 },
        'action' => { 'type' => 'close' },
        'times' => 1,
        'comment' => 'RTN15b/c6: Close WebSocket after 1s to trigger resume'
      }]
    )

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)
    # NOTE: recorded for the transient DISCONNECTED below.
    state_changes = record_state_changes(client.connection)

    # Connect through proxy
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    # Record connection identity before disconnect
    original_connection_id = client.connection.id
    original_connection_key = client.connection.key
    expect(original_connection_id).not_to be_nil
    expect(original_connection_key).not_to be_nil

    # Proxy closes connection after 1s; wait for disconnected then reconnected
    await_state_change(state_changes, :disconnected, timeout: 10)

    # Wait for SDK to resume
    await_state(client.connection, :connected, timeout: 15)

    # RTN15c6: Connection ID is preserved (successful resume)
    expect(client.connection.id).to eq(original_connection_id)

    # RTN15b: Second ws_connect URL includes resume={connectionKey}
    log = session.get_log
    connects = ws_connects(log)
    expect(connects.length).to be >= 2
    expect(connects[1]['queryParams']['resume']).to eq(original_connection_key)

    # No error reason on successful resume
    expect(client.connection.error_reason).to be_nil

    close_client(client, timeout: 10)
    session.close
  end

  # UTS: realtime/proxy/RTN15c7/failed-resume-new-connid-0
  it 'RTN15c7 - Failed resume gets new connectionId' do
    session = create_proxy_session(
      rules: [
        {
          'match' => { 'type' => 'delay_after_ws_connect', 'delayMs' => 1000 },
          'action' => { 'type' => 'close' },
          'times' => 1,
          'comment' => 'RTN15c7: Close WebSocket after 1s to trigger resume attempt'
        },
        {
          'match' => { 'type' => 'ws_frame_to_client', 'action' => 'CONNECTED', 'count' => 2 },
          'action' => {
            'type' => 'replace',
            'message' => {
              'action' => 4,
              'connectionId' => 'proxy-injected-new-id',
              'connectionKey' => 'proxy-injected-new-key',
              'connectionDetails' => {
                'connectionKey' => 'proxy-injected-new-key',
                'clientId' => nil,
                'maxMessageSize' => 65_536,
                'maxInboundRate' => 250,
                'maxOutboundRate' => 100,
                'maxFrameSize' => 524_288,
                'serverId' => 'test-server',
                'connectionStateTtl' => 120_000,
                'maxIdleInterval' => 15_000
              },
              'error' => { 'code' => 80_008, 'statusCode' => 400, 'message' => 'Unable to recover connection' }
            }
          },
          'times' => 1,
          'comment' => 'RTN15c7: Replace 2nd CONNECTED with failed resume (different connectionId + error 80008)'
        }
      ]
    )

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)
    # NOTE: recorded for the transient DISCONNECTED below.
    state_changes = record_state_changes(client.connection)

    # Connect through proxy — first CONNECTED passes through normally
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    # Record original identity
    original_connection_id = client.connection.id
    expect(original_connection_id).not_to be_nil
    expect(original_connection_id).not_to eq('proxy-injected-new-id')

    # Proxy closes connection after 1s; wait for disconnected then reconnected
    # SDK reconnects, but proxy replaces the CONNECTED response with a new connectionId
    # SDK should still reach CONNECTED, but with the new identity
    await_state_change(state_changes, :disconnected, timeout: 10)

    await_state(client.connection, :connected, timeout: 15)

    # RTN15c7: Connection ID changed (resume failed, got new connection)
    expect(client.connection.id).to eq('proxy-injected-new-id')
    expect(client.connection.id).not_to eq(original_connection_id)

    # Connection key updated to the new one
    expect(client.connection.key).to eq('proxy-injected-new-key')

    # Error reason is set indicating why resume failed
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80_008)

    # Connection is still CONNECTED (not FAILED — the server gave a new connection)
    expect(client.connection.state).to eq(:connected)

    # Verify resume was attempted in the proxy log
    log = session.get_log
    connects = ws_connects(log)
    expect(connects.length).to be >= 2
    expect(connects[1]['queryParams']['resume']).not_to be_nil

    close_client(client, timeout: 10)
    session.close
  end

  # UTS: realtime/proxy/RTN15h1/token-error-nonrenewable-failed-0
  it 'RTN15h1 - DISCONNECTED with token error, non-renewable token -> FAILED' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'delay_after_ws_connect', 'delayMs' => 1000 },
        'action' => {
          'type' => 'inject_to_client_and_close',
          'message' => {
            'action' => 6,
            'error' => { 'code' => 40_142, 'statusCode' => 401, 'message' => 'Token expired' }
          }
        },
        'times' => 1,
        'comment' => 'RTN15h1: Inject DISCONNECTED with token error (40142) after 1s'
      }]
    )

    # Provision a token via REST using the API key
    # NOTE: the specification requests an Ably Token from the sandbox with the API key. The
    # sandbox refuses any non-JWT token from a client declaring the server package with
    # 40167 (ably/specification#617), so the test signs a JWT with the same key instead. It
    # is still a bare token string, with nothing to renew it.
    key = sandbox.key(0)
    token_string = generate_jwt(key_name: key.key_name, key_secret: key.key_secret, client_type: UTS::SDK_CLIENT_TYPE)

    # Use the token string directly — no key, no authCallback. This makes the token
    # non-renewable.
    client = proxy_realtime_client(session, token: token_string)

    # Connect through proxy — initial connection succeeds with the real token
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    # Record state changes
    state_changes = []
    client.connection.on { |change| state_changes << change.current }

    # After 1s the proxy injects DISCONNECTED with 40142 and closes the socket.
    # The SDK has a non-renewable token, so it cannot renew -> FAILED.
    await_state(client.connection, :failed, timeout: 15)

    # RTN15h1: Ended in FAILED state
    expect(client.connection.state).to eq(:failed)

    # Error reason reflects the token error
    # RSA4a2: the SDK reports error code 40171 rather than the injected 40142, because it
    # has no means to renew the token (no key, no authCallback, no authUrl).
    # The statusCode is deliberately not asserted: RSA4a2 specifies the error code but not
    # the HTTP status, and SDKs differ (ably-js and ably-python use 403, matching the
    # ably-common error catalogue; not every SDK does).
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(40_171)

    # State changes should show the transition to FAILED
    # (may pass through DISCONNECTED briefly before FAILED)
    expect(state_changes).to include(:failed)

    # No need to close — already in FAILED state
    session.close
  end

  # UTS: realtime/proxy/RTN15h3/non-token-error-reconnects-0
  it 'RTN15h3 - DISCONNECTED with non-token error triggers reconnect' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'delay_after_ws_connect', 'delayMs' => 1000 },
        'action' => {
          'type' => 'inject_to_client_and_close',
          'message' => {
            'action' => 6,
            'error' => { 'code' => 80_003, 'statusCode' => 500, 'message' => 'Service temporarily unavailable' }
          }
        },
        'times' => 1,
        'comment' => 'RTN15h3: Inject DISCONNECTED with non-token error (80003) after 1s, once only'
      }]
    )

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    # Connect through proxy
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    # Record state changes
    state_changes = record_state_changes(client.connection)

    # After 1s the proxy injects DISCONNECTED with non-token error and closes.
    # The rule fires once, so the reconnection attempt passes through to the real server.

    # Wait for DISCONNECTED (from the injected message)
    await_state_change(state_changes, :disconnected, timeout: 10)

    # SDK should automatically reconnect
    await_state(client.connection, :connected, timeout: 15)

    # RTN15h3: SDK reconnected successfully (not FAILED)
    expect(client.connection.state).to eq(:connected)

    # State changes should show: disconnected -> connecting -> connected
    expect(state_changes.map(&:current)).to contain_in_order(:disconnected, :connecting, :connected)

    # Verify resume was attempted
    log = session.get_log
    connects = ws_connects(log)
    expect(connects.length).to be >= 2
    expect(connects[1]['queryParams']['resume']).not_to be_nil

    # No error reason after successful reconnection
    expect(client.connection.error_reason).to be_nil

    close_client(client, timeout: 10)
    session.close
  end

  # UTS: realtime/proxy/RTN15j/fatal-error-established-conn-0
  it 'RTN15j - Fatal ERROR on established connection' do
    session = create_proxy_session(rules: [])

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    # Connect through proxy
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    # Attach two channels in parallel
    channel_a = client.channels.get("fatal-error-a-#{random_id}")
    channel_b = client.channels.get("fatal-error-b-#{random_id}")
    [channel_a, channel_b].map { |channel| in_background { channel.attach(timeout: 15) } }.each(&:value)

    # Record state changes
    connection_state_changes = []
    client.connection.on { |change| connection_state_changes << change.current }
    channel_a_state_changes = []
    channel_a.on { |change| channel_a_state_changes << change.current }
    channel_b_state_changes = []
    channel_b.on { |change| channel_b_state_changes << change.current }

    # Inject a connection-level ERROR via proxy imperative action
    session.trigger_action(
      'type' => 'inject_to_client',
      'message' => {
        'action' => 9,
        'error' => { 'code' => 50_000, 'statusCode' => 500, 'message' => 'Internal server error' }
      }
    )

    # SDK should transition to FAILED
    await_state(client.connection, :failed, timeout: 15)

    # RTN15j: Connection is in FAILED state
    expect(client.connection.state).to eq(:failed)

    # Connection errorReason has the injected error
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(50_000)
    expect(client.connection.error_reason.status_code).to eq(500)

    # Both channels transitioned to FAILED
    expect(channel_a.state).to eq(:failed)
    expect(channel_b.state).to eq(:failed)

    # Channel errors match the connection error
    expect(channel_a.error_reason).not_to be_nil
    expect(channel_a.error_reason.code).to eq(50_000)
    expect(channel_b.error_reason).not_to be_nil
    expect(channel_b.error_reason.code).to eq(50_000)

    # State change sequences
    expect(connection_state_changes).to include(:failed)
    expect(channel_a_state_changes).to include(:failed)
    expect(channel_b_state_changes).to include(:failed)

    # No reconnection attempted — only the original ws_connect in the proxy log
    log = session.get_log
    connects = ws_connects(log)
    expect(connects.length).to eq(1)

    # No need to close — already in FAILED state
    session.close
  end

  # UTS: realtime/proxy/RTN14h/resume-after-ttl-expiry-0
  it 'RTN14h - reconnection still resumes after connectionStateTtl expiry' do
    # NOTE: uts-proxy (v0.3.0, and main) has no "__PASSTHROUGH__" placeholder: a replace
    # rule sends its message verbatim, so the client's connection key is the literal string
    # "__PASSTHROUGH__" and the server answers the resume with a new connection and "invalid
    # connection key", not because the TTL passed. The client-side behaviour RTN14h covers,
    # resuming after SUSPENDED, and every assertion below are unaffected.
    session = create_proxy_session(
      rules: [
        {
          'match' => { 'type' => 'ws_frame_to_client', 'action' => 'CONNECTED', 'count' => 1 },
          'action' => {
            'type' => 'replace',
            'message' => {
              'action' => 4,
              'connectionId' => 'proxy-ttl-test-id',
              'connectionKey' => '__PASSTHROUGH__',
              'connectionDetails' => {
                'connectionKey' => '__PASSTHROUGH__',
                'clientId' => nil,
                'maxMessageSize' => 65_536,
                'maxInboundRate' => 250,
                'maxOutboundRate' => 100,
                'maxFrameSize' => 524_288,
                'serverId' => 'test-server',
                'connectionStateTtl' => 2000,
                'maxIdleInterval' => 15_000
              }
            }
          },
          'times' => 1,
          'comment' => 'RTN14h: Replace 1st CONNECTED to set short connectionStateTtl (2s) and known connectionId'
        },
        {
          'match' => { 'type' => 'delay_after_ws_connect', 'delayMs' => 1000 },
          'action' => { 'type' => 'close' },
          'times' => 1,
          'comment' => 'RTN14h: Close connection after 1s — client enters DISCONNECTED with 2s TTL'
        },
        {
          'match' => { 'type' => 'ws_connect', 'count' => 2 },
          'action' => { 'type' => 'refuse_connection' },
          'times' => 1,
          'comment' => 'RTN14h: Refuse 2nd ws_connect — keeps client disconnected until TTL expires and SUSPENDED fires'
        }
      ]
    )

    # NOTE: ably-ruby's suspended_retry_timeout is in seconds.
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback, suspended_retry_timeout: 1)

    # Connect through proxy — first CONNECTED is replaced with short TTL and known connectionId
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    # Verify proxy-injected connectionId
    expect(client.connection.id).to eq('proxy-ttl-test-id')

    # T=1s: proxy closes connection -> DISCONNECTED
    # T=1-3s: retry attempt is refused -> stays DISCONNECTED
    # T=3s: connectionStateTtl(2s) expires -> SUSPENDED
    # T=4s: suspendedRetryTimeout(1s) fires -> ws_connect that still attempts a
    #       resume (RTN14h); the server has discarded the state, so it responds
    #       with a new connectionId -> CONNECTED

    await_state(client.connection, :suspended, timeout: 15)

    # After suspended, SDK makes a fresh connection
    await_state(client.connection, :connected, timeout: 15)

    # The server discarded the connection state, so the resume failed server-side
    # and the connection ID changed.
    expect(client.connection.id).not_to eq('proxy-ttl-test-id')

    # Verify the proxy log shows at least 3 ws_connects
    log = session.get_log
    connects = ws_connects(log)
    expect(connects.length).to be >= 3

    # First ws_connect: initial — no resume
    expect(connects[0]['queryParams']['resume']).to be_nil

    # RTN14h: the reconnection made after the TTL expired and the connection became
    # suspended still attempts a resume, so it carries the resume query param.
    last_ws_connect = connects[connects.length - 1]
    expect(last_ws_connect['queryParams']['resume']).not_to be_nil

    close_client(client, timeout: 10)
    session.close
  end

  # UTS: realtime/proxy/RTN19a/unacked-resent-on-resume-0
  it 'RTN19a/a2 - Unacked messages resent on new transport after resume' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'ws_frame_to_client', 'action' => 'ACK' },
        'action' => { 'type' => 'suppress' },
        'times' => 1,
        'comment' => 'RTN19a: Suppress the first ACK so the SDK has a pending unacked message'
      }]
    )

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    # Connect through proxy
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    # Attach a channel
    channel = client.channels.get('test-resend-unacked')
    in_background { channel.attach }
    await_state(channel, :attached, timeout: 15)

    # Start a publish — do NOT await it yet.
    # The message is sent to the server, but the ACK is suppressed by the proxy rule.
    publish_future = in_background { channel.publish('event', 'test-data') }

    # Poll the proxy log until we can confirm both:
    #   (a) the MESSAGE frame has been sent client->server (action==15)
    #   (b) the ACK frame has been suppressed server->client (action==1 with ruleMatched)
    # This avoids a fixed sleep and ensures the disconnect fires at the right moment.
    poll_until('the MESSAGE sent and its ACK suppressed', timeout: 10) do
      log = session.get_log
      message_sent = log.any? do |event|
        event['type'] == 'ws_frame' && event['direction'] == 'client_to_server' && event.dig('message', 'action') == 15
      end
      ack_suppressed = log.any? do |event|
        event['type'] == 'ws_frame' && event['direction'] == 'server_to_client' &&
          event.dig('message', 'action') == 1 && !event['ruleMatched'].nil?
      end
      message_sent && ack_suppressed
    end

    # Close the connection — the SDK has an unacked message pending
    session.trigger_action('type' => 'close')

    # SDK reconnects and resumes (the ACK suppression rule already fired once,
    # so the reconnected session passes ACKs through normally)
    # NOTE: the client may not have seen the close yet, so this can return at once; the
    # wait for the publish below covers the reconnection.
    await_state(client.connection, :connected, timeout: 15)

    # Now await the publish — it should complete successfully after the message
    # is resent on the new transport and ACKed
    expect(publish_future.join(15)).not_to be_nil

    # The publish completed successfully (no exception thrown)
    expect(publish_future).not_to be_alive
    expect { publish_future.value }.not_to raise_error

    # Verify resume occurred
    log = session.get_log
    connects = ws_connects(log)
    expect(connects.length).to be >= 2
    expect(connects[1]['queryParams']['resume']).not_to be_nil

    # RTN19a: The MESSAGE frame was sent on both transports (original + resend)
    message_frames = log.select do |event|
      event['type'] == 'ws_frame' && event['direction'] == 'client_to_server' &&
        event.dig('message', 'action') == 15 # MESSAGE
    end
    expect(message_frames.length).to be >= 2

    # RTN19a2: On successful resume, the resent message has the same msgSerial
    expect(message_frames[0]['message']['msgSerial']).to eq(message_frames[1]['message']['msgSerial'])

    # Successful resume: connectionId preserved
    expect(connects[1]['queryParams']['resume']).not_to be_nil

    close_client(client, timeout: 10)
    session.close
  end

  # UTS: realtime/proxy/RTN16d/recovery-preserves-connid-0
  it 'RTN16d - Successful recovery preserves connectionId and updates connectionKey' do
    # Step 1: Establish an initial connection and obtain a recovery key.
    session_1 = create_proxy_session(rules: [])

    client_1 = proxy_realtime_client(session_1, auth_callback: jwt_auth_callback)
    # NOTE: recorded for the transient DISCONNECTED below.
    client_1_state_changes = record_state_changes(client_1.connection)

    # Step 2: Create a second client using the recovery key.
    session_2 = create_proxy_session(rules: [])

    # --- Phase 1: Obtain recovery key from first client ---

    in_background { client_1.connect }
    await_state(client_1.connection, :connected, timeout: 15)

    original_connection_id = client_1.connection.id
    original_connection_key = client_1.connection.key
    expect(original_connection_id).not_to be_nil

    # Attach a channel so it appears in the recovery key
    channel_1 = client_1.channels.get("recovery-test-#{random_id}")
    in_background { channel_1.attach }
    await_state(channel_1, :attached, timeout: 15)

    # Get the recovery key
    recovery_key = client_1.connection.create_recovery_key
    expect(recovery_key).not_to be_nil

    # Close the first client's transport WITHOUT closing the Ably connection gracefully.
    # We want the server to keep the connection state alive for recovery.
    # Use session_1.trigger_action to forcibly close the WebSocket.
    session_1.trigger_action('type' => 'close')

    # Wait for the client to detect the disconnect
    await_state_change(client_1_state_changes, :disconnected, timeout: 10)

    # Close client_1 without allowing it to reconnect
    in_background { client_1.connection.close }
    await_state(client_1.connection, :closed, timeout: 10)
    session_1.close

    # --- Phase 2: Recover using the recovery key ---

    client_2 = proxy_realtime_client(session_2, auth_callback: jwt_auth_callback, recover: recovery_key)

    in_background { client_2.connect }
    await_state(client_2.connection, :connected, timeout: 15)

    # RTN16d: Connection ID is preserved (same as original connection)
    expect(client_2.connection.id).to eq(original_connection_id)

    # RTN16d: Connection key is updated (new key from server)
    expect(client_2.connection.key).not_to be_nil
    expect(client_2.connection.key).not_to eq(original_connection_key)

    # RTN16k: Verify the recover query parameter was sent via proxy log
    log = session_2.get_log
    connects = ws_connects(log)
    expect(connects.length).to be >= 1
    expect(connects[0]['queryParams']['recover']).to eq(original_connection_key)

    # No resume param (this is recovery, not resume)
    expect(connects[0]['queryParams']['resume']).to be_nil

    # No error on successful recovery
    expect(client_2.connection.error_reason).to be_nil

    close_client(client_2, timeout: 10)
    session_2.close
  end

  # UTS: realtime/proxy/RTN16l/recovery-failure-fresh-conn-0
  it 'RTN16l - Recovery failure treated as fresh connection (per RTN15c7)' do
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'ws_frame_to_client', 'action' => 'CONNECTED', 'count' => 1 },
        'action' => {
          'type' => 'replace',
          'message' => {
            'action' => 4,
            'connectionId' => 'recovery-failed-new-id',
            'connectionKey' => 'recovery-failed-new-key',
            'connectionDetails' => {
              'connectionKey' => 'recovery-failed-new-key',
              'clientId' => nil,
              'maxMessageSize' => 65_536,
              'maxInboundRate' => 250,
              'maxOutboundRate' => 100,
              'maxFrameSize' => 524_288,
              'serverId' => 'test-server',
              'connectionStateTtl' => 120_000,
              'maxIdleInterval' => 15_000
            },
            'error' => { 'code' => 80_008, 'statusCode' => 400, 'message' => 'Unable to recover connection' }
          }
        },
        'times' => 1,
        'comment' => 'RTN16l: Replace CONNECTED with recovery failure (new connectionId + error 80008)'
      }]
    )

    # Use a fabricated recovery key. The connectionKey doesn't need to be valid since the
    # proxy will replace the server response anyway.
    fabricated_recovery_key = JSON.generate(
      'connectionKey' => 'stale-old-key',
      'msgSerial' => 99,
      'channelSerials' => { 'old-channel' => 'old-serial' }
    )

    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback, recover: fabricated_recovery_key)

    # Connect with the fabricated recovery key
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    # RTN16l + RTN15c7: Connection got a new ID (recovery failed)
    expect(client.connection.id).to eq('recovery-failed-new-id')
    expect(client.connection.key).to eq('recovery-failed-new-key')

    # RTN15c7: Error is set on the connection indicating recovery failure
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(80_008)

    # Connection is still CONNECTED (not FAILED — the server gave a new connection)
    expect(client.connection.state).to eq(:connected)

    # Verify the recover param was sent via proxy log
    log = session.get_log
    connects = ws_connects(log)
    expect(connects.length).to be >= 1
    expect(connects[0]['queryParams']['recover']).to eq('stale-old-key')

    close_client(client, timeout: 10)
    session.close
  end
end
