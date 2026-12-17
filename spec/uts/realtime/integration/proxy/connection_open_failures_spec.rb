# frozen_string_literal: true

# Derived from uts/realtime/integration/proxy/connection_open_failures.md in ably/specification.
#
# Spec points: RTN14a, RTN14b, RTN14c, RTN14d, RTN14g

require 'uts/uts_helper'

# Proxy integration tests run through ably/uts-proxy (spec/uts/helpers/proxy.rb). The
# client uses JSON so the proxy can read its frames. The specification's AFTER EACH
# cleanup is the harness's: every client is closed, then every session.
RSpec.describe 'UTS realtime/integration/proxy/connection_open_failures' do
  # UTS: realtime/proxy/RTN14a/fatal-connect-error-0
  it 'RTN14a - Fatal error during connection open causes FAILED' do
    # Create proxy session that replaces the first CONNECTED with a fatal ERROR
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'ws_frame_to_client', 'action' => 'CONNECTED' },
        'action' => {
          'type' => 'replace',
          'message' => {
            'action' => 9,
            'error' => { 'code' => 40_005, 'statusCode' => 400, 'message' => 'Invalid key' }
          }
        },
        'times' => 1,
        'comment' => 'RTN14a: Replace CONNECTED with fatal ERROR'
      }]
    )

    # NOTE: the specification gives key:, which RSC18 refuses without TLS; a JWT authCallback stands in.
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    # Record state changes for sequence verification
    state_changes = record_state_changes(client.connection)

    # Start connection
    in_background { client.connect }

    # Wait for FAILED state
    await_state(client.connection, :failed, timeout: 15)

    # Connection transitioned to FAILED
    expect(client.connection.state).to eq(:failed)

    # Error reason is set from the injected ERROR message
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(40_005)
    expect(client.connection.error_reason.status_code).to eq(400)

    # State sequence includes CONNECTING -> FAILED
    expect(state_changes.map(&:current)).to contain_in_order(:connecting, :failed)

    # Connection ID/key not set (never received real CONNECTED)
    expect(client.connection.id).to be_nil
    expect(client.connection.key).to be_nil
  end

  # UTS: realtime/proxy/RTN14b/token-error-renew-reconnect-0
  it 'RTN14b - Token error during connection, SDK renews and reconnects' do
    # Track authCallback invocations
    auth_callback_calls = []

    # Create proxy session that injects token error on first CONNECTED only
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'ws_frame_to_client', 'action' => 'CONNECTED' },
        'action' => {
          'type' => 'replace',
          'message' => {
            'action' => 9,
            'error' => { 'code' => 40_142, 'statusCode' => 401, 'message' => 'Token expired' }
          }
        },
        'times' => 1,
        'comment' => 'RTN14b: Token error on first connect, renewal should succeed'
      }]
    )

    # Use token auth with authCallback so the SDK can renew
    # NOTE: the specification's authCallback requests a token from the sandbox with the API
    # key. The sandbox refuses any non-JWT token from a client declaring the server package
    # with 40167 (ably/specification#617), so the callback signs a JWT instead, as
    # jwt_auth_callback does. Each call is still counted.
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback(calls: auth_callback_calls))

    # Record state changes for sequence verification
    state_changes = record_state_changes(client.connection)

    # Start connection
    in_background { client.connect }

    # SDK should see token error, renew token, reconnect, and reach CONNECTED
    await_state(client.connection, :connected, timeout: 30)

    # Successfully connected after token renewal
    expect(client.connection.state).to eq(:connected)

    # Connection properties are set (from the real CONNECTED on second attempt)
    expect(client.connection.id).not_to be_nil
    expect(client.connection.key).not_to be_nil

    # authCallback was called at least twice (initial token + renewal)
    expect(auth_callback_calls.length).to be >= 2

    # State sequence shows the SDK went through CONNECTING, then back to CONNECTING after error,
    # and finally reached CONNECTED
    expect(state_changes.map(&:current)).to contain_in_order(:connecting, :connected)

    # Proxy event log shows two WebSocket connections
    log = session.get_log
    ws_connects = log.select { |event| event['type'] == 'ws_connect' }
    expect(ws_connects.length).to be >= 2

    # No residual error reason on successful connection
    expect(client.connection.error_reason).to be_nil
  end

  # UTS: realtime/proxy/RTN14d/retry-after-refused-0
  it 'RTN14d - Retry after connection refused' do
    # Create proxy session that refuses the first WebSocket connection
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'ws_connect', 'count' => 1 },
        'action' => { 'type' => 'refuse_connection' },
        'times' => 1,
        'comment' => 'RTN14d: Refuse first WebSocket connection'
      }]
    )

    # NOTE: the specification gives key:, which RSC18 refuses without TLS; a JWT authCallback stands in.
    # NOTE: ably-ruby's disconnected_retry_timeout is in seconds.
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback, disconnected_retry_timeout: 2)

    # Record state changes for sequence verification
    state_changes = record_state_changes(client.connection)

    # Start connection
    in_background { client.connect }

    # SDK should fail on first attempt, go DISCONNECTED, retry, then reach CONNECTED
    await_state(client.connection, :connected, timeout: 30)

    # Successfully connected after retry
    expect(client.connection.state).to eq(:connected)

    # Connection properties are set
    expect(client.connection.id).not_to be_nil
    expect(client.connection.key).not_to be_nil

    # State sequence shows CONNECTING -> DISCONNECTED -> CONNECTING -> CONNECTED
    expect(state_changes.map(&:current)).to contain_in_order(:connecting, :disconnected, :connecting, :connected)

    # Proxy event log shows two WebSocket connection attempts
    log = session.get_log
    ws_connects = log.select { |event| event['type'] == 'ws_connect' }
    expect(ws_connects.length).to be >= 2
  end

  # UTS: realtime/proxy/RTN14g/server-error-causes-failed-0
  it 'RTN14g - Connection-level ERROR during open causes FAILED' do
    # Create proxy session that replaces the first CONNECTED with a server ERROR
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'ws_frame_to_client', 'action' => 'CONNECTED' },
        'action' => {
          'type' => 'replace',
          'message' => {
            'action' => 9,
            'error' => { 'code' => 50_000, 'statusCode' => 500, 'message' => 'Internal server error' }
          }
        },
        'times' => 1,
        'comment' => 'RTN14g: Connection-level ERROR (server error) during open'
      }]
    )

    # NOTE: the specification gives key:, which RSC18 refuses without TLS; a JWT authCallback stands in.
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    # Record state changes for sequence verification
    state_changes = record_state_changes(client.connection)

    # Start connection
    in_background { client.connect }

    # Wait for FAILED state
    await_state(client.connection, :failed, timeout: 15)

    # Connection transitioned to FAILED
    expect(client.connection.state).to eq(:failed)

    # Error reason is set from the injected ERROR message
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(50_000)
    expect(client.connection.error_reason.status_code).to eq(500)
    expect(client.connection.error_reason.message).to eq('Internal server error')

    # State sequence includes CONNECTING -> FAILED
    expect(state_changes.map(&:current)).to contain_in_order(:connecting, :failed)

    # Connection ID/key not set
    expect(client.connection.id).to be_nil
    expect(client.connection.key).to be_nil
  end

  # UTS: realtime/proxy/RTN14c/connection-timeout-0
  it 'RTN14c - Connection timeout (no CONNECTED received)' do
    # Create proxy session that suppresses all CONNECTED messages
    session = create_proxy_session(
      rules: [{
        'match' => { 'type' => 'ws_frame_to_client', 'action' => 'CONNECTED' },
        'action' => { 'type' => 'suppress' },
        'comment' => 'RTN14c: Suppress CONNECTED to force timeout'
      }]
    )

    # NOTE: the specification gives key:, which RSC18 refuses without TLS; a JWT authCallback stands in.
    # NOTE: ably-ruby's realtime_request_timeout is in seconds.
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback, realtime_request_timeout: 3)

    # Record state changes for sequence verification
    state_changes = record_state_changes(client.connection)

    # Start connection
    in_background { client.connect }

    # SDK should time out waiting for CONNECTED and transition to DISCONNECTED
    await_state(client.connection, :disconnected, timeout: 15)

    # Connection timed out and transitioned to DISCONNECTED
    expect(client.connection.state).to eq(:disconnected)

    # Error reason indicates timeout
    error_reason = client.connection.error_reason
    expect(error_reason).not_to be_nil
    expect(error_reason.message.include?('timeout') || [50_003, 80_003].include?(error_reason.code)).to be(true),
      "expected a timeout error, got #{error_reason.code}: #{error_reason.message}"

    # State sequence includes CONNECTING -> DISCONNECTED
    expect(state_changes.map(&:current)).to contain_in_order(:connecting, :disconnected)

    # Connection ID/key not set (CONNECTED was never received)
    expect(client.connection.id).to be_nil
    expect(client.connection.key).to be_nil
  end
end
