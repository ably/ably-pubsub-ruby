# frozen_string_literal: true

# Derived from uts/realtime/integration/proxy/heartbeat.md in ably/specification.
#
# Spec points: RTN23a

require 'uts/uts_helper'
require 'time'

# Proxy integration tests run through ably/uts-proxy (spec/uts/helpers/proxy.rb). The
# client authenticates with a JWT the test signs (jwt_auth_callback), as the
# specification asks, and uses JSON so the proxy can read its frames. The specification's
# AFTER EACH cleanup is the harness's: every client is closed, then every session.
RSpec.describe 'UTS realtime/integration/proxy/heartbeat' do
  # UTS: realtime/proxy/RTN23a/heartbeat-starvation-reconnect-0
  it 'RTN23a - Heartbeat starvation causes disconnect and reconnect' do
    # RTN23a's window is maxIdleInterval + realtimeRequestTimeout. Set realtimeRequestTimeout
    # below its TO3l11 default of 10000 to shorten the wait.
    realtime_request_timeout = 5000

    # Withhold every HEARTBEAT the server sends to the client.
    session = create_proxy_session(
      timeout_ms: 60_000,
      rules: [{
        'match' => { 'type' => 'ws_frame_to_client', 'action' => 'HEARTBEAT' },
        'action' => { 'type' => 'suppress' },
        'comment' => "RTN23a: withhold server HEARTBEATs so the client's idle timer expires"
      }]
    )

    # NOTE: ably-ruby's realtime_request_timeout is in seconds.
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback,
                                            realtime_request_timeout: realtime_request_timeout / 1000)

    # Record state changes for sequence verification
    state_changes = record_state_changes(client.connection)

    # Start connection
    in_background { client.connect }

    await_state(client.connection, :connected, timeout: 15)

    # Capture connection details from the first connection
    first_connection_id = client.connection.id
    first_connection_key = client.connection.key
    expect(first_connection_id).not_to be_nil
    expect(first_connection_key).not_to be_nil

    # RTN23a: the idle window is the maxIdleInterval from the CONNECTED on this transport,
    # plus realtimeRequestTimeout. Read maxIdleInterval from the CONNECTED frame in the log.
    log = session.get_log
    connected_frame = log.find do |event|
      event['type'] == 'ws_frame' && event['direction'] == 'server_to_client' && event.dig('message', 'action') == 4
    end
    max_idle_interval = connected_frame.dig('message', 'connectionDetails', 'maxIdleInterval')
    # CD2h: 0 would mean the server allows unlimited inactivity, and nothing would time out
    expect(max_idle_interval).to be > 0
    idle_window = max_idle_interval + realtime_request_timeout

    # Nothing reaches the client after CONNECTED, so it drops the transport idle_window
    # later and reconnects at once (RTN15a).
    poll_until('the disconnect and reconnect cycle', interval: 0.5, timeout: (idle_window / 1000.0) + 15) do
      contain_in_order(:connected, :disconnected, :connecting, :connected).matches?(state_changes.map(&:current))
    end

    # RTN15c6: the resume succeeded, so the client is connected to the same connection
    expect(client.connection.state).to eq(:connected)
    expect(client.connection.id).to eq(first_connection_id)
    expect(client.connection.key).not_to be_nil

    # State sequence shows: connected -> disconnected -> reconnecting -> connected
    expect(state_changes.map(&:current)).to contain_in_order(:connecting, :connected, :disconnected, :connecting, :connected)

    # Proxy event log confirms two WebSocket connections
    log = session.get_log
    ws_connects = log.select { |event| event['type'] == 'ws_connect' }
    expect(ws_connects.length).to be >= 2

    # RTN15b1: the second connection resumes the first, using its connection key
    expect(ws_connects[1]['queryParams']['resume']).to eq(first_connection_key)

    # RTN23a: the client dropped the first transport itself
    first_disconnect = log.find { |event| event['type'] == 'ws_disconnect' }
    expect(first_disconnect['initiator']).to eq('client')
    expect(Time.iso8601(first_disconnect['timestamp'])).to be < Time.iso8601(ws_connects[1]['timestamp'])

    # The proxy relayed no server frame between CONNECTED and the drop
    connected_at = Time.iso8601(connected_frame['timestamp'])
    dropped_at = Time.iso8601(first_disconnect['timestamp'])
    relayed_after_connected = log.select do |event|
      next false unless event['type'] == 'ws_frame' && event['direction'] == 'server_to_client'

      at = Time.iso8601(event['timestamp'])
      at > connected_at && at < dropped_at && event['ruleMatched'].nil?
    end
    expect(relayed_after_connected).to be_empty

    # The drop came no sooner than the idle window
    drop_after_ms = (dropped_at - connected_at) * 1000
    expect(drop_after_ms).to be >= idle_window
  end
end
