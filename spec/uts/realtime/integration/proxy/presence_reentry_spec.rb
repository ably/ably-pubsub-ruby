# frozen_string_literal: true

# Derived from uts/realtime/integration/proxy/presence_reentry.md in ably/specification.
#
# Spec points: RTP17i, RTP17g

require 'uts/uts_helper'
require 'time'

# Proxy integration tests run through ably/uts-proxy (spec/uts/helpers/proxy.rb). The
# client authenticates with a JWT the test signs (jwt_auth_callback) carrying the
# clientId "client-a", as the specification asks, and uses JSON so the proxy can read its
# frames. The specification's AFTER EACH cleanup is the harness's: every client is
# closed, then every session.
RSpec.describe 'UTS realtime/integration/proxy/presence_reentry' do
  # The specification's log.filter(e => e.type == "ws_frame" AND e.direction ==
  # "client_to_server" AND e.message.action == 14).
  def presence_frames_to_server(log)
    log.select do |event|
      event['type'] == 'ws_frame' && event['direction'] == 'client_to_server' && event.dig('message', 'action') == 14
    end
  end

  # UTS: realtime/proxy/RTP17i/reenter-on-non-resumed-0
  it 'RTP17i, RTP17g - Automatic presence re-enter on non-resumed reattach' do
    channel_name = "test-rtp17i-#{random_id}"

    # Create proxy session with clean passthrough (no fault rules)
    session = create_proxy_session(rules: [])

    # client: the presence member, connects through the proxy so we can inject ATTACHED
    # Needs a clientId for presence — use authCallback with JWT that includes clientId
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback(client_id: 'client-a'))

    channel = client.channels.get(channel_name)

    # Phase 1 — Establish real presence state

    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    channel.attach
    channel.presence.enter('hello')

    # Phase 2 — Count PRESENCE frames in the log before injection

    log_before = session.get_log
    presence_frames_before = presence_frames_to_server(log_before).length

    # Phase 3 — Inject ATTACHED with resumed=false (flags=0)
    # This triggers RTP17i re-entry without needing an actual disconnect

    session.trigger_action(
      'type' => 'inject_to_client',
      'message' => {
        'action' => 11,
        'channel' => channel_name,
        'flags' => 0,
        'error' => { 'code' => 91_001, 'statusCode' => 500, 'message' => 'Continuity lost' }
      }
    )

    # Phase 4 — Poll until a new PRESENCE frame appears in the log

    poll_until('a new PRESENCE frame from the client', interval: 0.2, timeout: 10) do
      log = session.get_log
      presence_frames = presence_frames_to_server(log)
      presence_frames.length > presence_frames_before
    end

    # Get final proxy log
    log_after = session.get_log
    all_presence_frames = presence_frames_to_server(log_after)

    # At least one new PRESENCE frame was sent after the injection
    expect(all_presence_frames.length).to be > presence_frames_before

    # The last (most recent) re-enter frame should contain the presence data
    reenter_frame = all_presence_frames[all_presence_frames.length - 1]
    expect(reenter_frame['message']['presence']).not_to be_nil
    expect(reenter_frame['message']['presence'].length).to be >= 1

    # RTP17g: re-enter uses stored clientId, data, and ENTER action
    reenter_msg = reenter_frame['message']['presence'][0]
    expect(reenter_msg['clientId']).to eq('client-a')
    expect(reenter_msg['data']).to eq('hello')
    expect(reenter_msg['action']).to eq(2) # ENTER

    # Channel should still be attached and connection still connected
    expect(channel.state).to eq(:attached)
    expect(client.connection.state).to eq(:connected)
  end

  # UTS: realtime/proxy/RTP17i/reenter-after-disconnect-1
  it 'RTP17i - Presence re-enter after real disconnect' do
    channel_name = "test-rtp17i-real-#{random_id}"

    # Create proxy session with two fault rules:
    # 1. Close the WebSocket 3s after connect (giving time to attach + enter presence)
    # 2. Replace the 2nd ATTACHED on the channel with a non-resumed one
    session = create_proxy_session(
      rules: [
        {
          'match' => { 'type' => 'delay_after_ws_connect', 'delayMs' => 3000 },
          'action' => { 'type' => 'close' },
          'times' => 1,
          'comment' => 'RTP17i: Close WebSocket after 3s to trigger reconnect'
        },
        {
          'match' => { 'type' => 'ws_frame_to_client', 'action' => 'ATTACHED', 'channel' => channel_name, 'count' => 2 },
          'action' => {
            'type' => 'replace',
            'message' => {
              'action' => 11,
              'channel' => channel_name,
              'flags' => 0,
              'error' => { 'code' => 91_001, 'statusCode' => 500, 'message' => 'Continuity lost' }
            }
          },
          'times' => 1,
          'comment' => 'RTP17i: Replace 2nd ATTACHED with non-resumed to trigger re-entry'
        }
      ]
    )

    # client_a: the presence member, connects through the proxy
    client_a = proxy_realtime_client(session, auth_callback: jwt_auth_callback(client_id: 'client-a'))

    channel_a = client_a.channels.get(channel_name)

    # NOTE: the client leaves DISCONNECTED at once to reconnect (RTN15a), so the wait for
    # it is on the recorded connection state changes rather than the current state.
    connection_state_changes = record_state_changes(client_a.connection)

    # Phase 1 — Establish presence before the proxy closes the connection

    in_background { client_a.connect }
    await_state(client_a.connection, :connected, timeout: 15)

    channel_a.attach
    channel_a.presence.enter('hello')

    # Phase 2 — Wait for the temporal trigger to fire (at T+3s) and for reconnect

    # The proxy's delay_after_ws_connect rule closes the WebSocket at T+3s
    await_state_change(connection_state_changes, :disconnected, timeout: 10)
    await_state(client_a.connection, :connected, timeout: 15)

    # Wait for the channel to reattach (the 2nd ATTACHED will be replaced with non-resumed)
    await_state(channel_a, :attached, timeout: 15)

    # Phase 3 — Poll until a PRESENCE frame appears in the log after the 2nd ws_connect

    poll_until('a PRESENCE frame from the client after the second ws_connect', interval: 0.2, timeout: 10) do
      log = session.get_log
      ws_connects = log.select { |event| event['type'] == 'ws_connect' }
      next false if ws_connects.length < 2

      second_connect_time = Time.iso8601(ws_connects[1]['timestamp'])
      presence_after_reconnect = presence_frames_to_server(log).select do |event|
        Time.iso8601(event['timestamp']) > second_connect_time
      end
      presence_after_reconnect.length.positive?
    end

    # Get final proxy log
    log = session.get_log
    ws_connects = log.select { |event| event['type'] == 'ws_connect' }
    second_connect_time = Time.iso8601(ws_connects[1]['timestamp'])

    reenter_frames = presence_frames_to_server(log).select do |event|
      Time.iso8601(event['timestamp']) > second_connect_time
    end

    expect(reenter_frames.length).to be >= 1

    # Check the first re-enter frame
    reenter_frame = reenter_frames[0]
    expect(reenter_frame['message']['presence']).not_to be_nil
    expect(reenter_frame['message']['presence'].length).to be >= 1

    # RTP17g: re-enter uses stored clientId, data, and ENTER action
    reenter_msg = reenter_frame['message']['presence'][0]
    expect(reenter_msg['clientId']).to eq('client-a')
    expect(reenter_msg['data']).to eq('hello')
    expect(reenter_msg['action']).to eq(2) # ENTER

    # Channel is still attached and connection is still connected
    expect(channel_a.state).to eq(:attached)
    expect(client_a.connection.state).to eq(:connected)
  end
end
