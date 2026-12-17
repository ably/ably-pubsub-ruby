# frozen_string_literal: true

# Derived from uts/realtime/unit/client/realtime_client.md in ably/specification.
#
# Spec points: RTC1, RTC1a, RTC1b, RTC1c, RTC1f, RTC2, RTC3, RTC4, RTC12, RTC13, RTC15, RTC16, RTC17
#
# This specification uses mock calls the mock WebSocket specification doesn't define.
# NOTE: they are mapped onto UTS::MockWebSocket as follows.
#
# - create_mock_websocket() is UTS::MockWebSocket.new, with no handler, so a connection
#   attempt waits for mock_ws.await_connection_attempt.
# - mock_ws.on_connect(respond_with: CONNECTED_MESSAGE) is an on_connection_attempt handler
#   that answers with conn.respond_with_success(connected_message).
# - mock_ws.on_message(action: CLOSE, respond_with: CLOSED_MESSAGE) is an
#   on_message_from_client handler that answers a CLOSE with closed_message.
#
# AWAIT client.connection.once(ConnectionEvent.connected), and the same for closed, waits
# for the state: the event may already have been emitted by the time a listener could be
# added. Where the state is transient (disconnected), the test listens with once before
# the step that causes it.
#
# The specification's IS checks (client.connection IS Connection) follow its own guidance
# for weakly typed languages: they check the object has the interface's methods.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/client/realtime_client' do
  # The specification's encode_recovery_key({ connectionKey, msgSerial, channelSerials }):
  # a recovery key in the form Connection#create_recovery_key produces.
  def encode_recovery_key(connection_key:, msg_serial:, channel_serials:)
    Ably::PubSub::Realtime::RecoveryKeyContext.new(connection_key, msg_serial, channel_serials).to_json
  end

  # UTS: realtime/unit/RTC12/constructor-string-detection-0
  it 'RTC12 - Constructor String Argument Detection' do
    skip 'harness: realtime_client cannot build a client from a String (the key-or-token constructor)'

    # NOTE: the specification gives no pseudocode. It points at
    # uts/test/realtime/unit/client/client_options.md (RSC1, RSC1a, RSC1c), which doesn't
    # exist, and lists the cases below.
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    # API key string ("appId.keyId:keySecret") -> Basic auth
    client = realtime_client(mock_ws, 'appId.keyId:keySecret')
    expect(client.auth.using_basic_auth?).to be(true)
    close_client(client)

    # Token string (no ":" delimiter) -> Token auth
    client = realtime_client(mock_ws, 'appId.tokenWithoutColon')
    expect(client.auth.using_token_auth?).to be(true)
    close_client(client)

    # Empty string -> Error
    expect { realtime_client(mock_ws, '') }.to raise_error(StandardError)
  end

  # UTS: realtime/unit/RTC12/invalid-arguments-error-1
  it 'RTC12 - Invalid Arguments Error',
     deviation: 'no credentials raises an ArgumentError at construction, without code 40106 (as RSC1b)' do
    # NOTE: the specification gives no pseudocode; it points at
    # uts/rest/unit/auth/auth_scheme.md (RSC1b). As in that test, the error may come from
    # the constructor, so construction is inside the expectation.
    mock_ws = UTS::MockWebSocket.new

    expect { realtime_client(mock_ws, key: nil) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40106)
    }
  end

  # UTS: realtime/unit/RTC2/connection-attribute-0
  it 'RTC2 - Connection Attribute' do
    mock_ws = UTS::MockWebSocket.new

    # Create client with autoConnect: false to avoid immediate connection
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    expect(client.connection).not_to be_nil
    expect(client.connection).to respond_to(:connect, :close, :state)
    expect(client.connection.state).to eq(:initialized)
    close_client(client)
  end

  # UTS: realtime/unit/RTC3/channels-attribute-0
  it 'RTC3 - Channels Attribute' do
    channel_name = "test-RTC3-#{random_id}"

    mock_ws = UTS::MockWebSocket.new
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    expect(client.channels).not_to be_nil
    expect(client.channels).to respond_to(:get, :release)

    # Should be able to get/create channels
    channel = client.channels.get(channel_name)
    expect(channel).to respond_to(:attach, :detach, :publish, :subscribe, :state)
    expect(channel.name).to eq(channel_name)
    close_client(client)
  end

  # UTS: realtime/unit/RTC4/auth-attribute-0
  it 'RTC4 - Auth Attribute' do
    mock_ws = UTS::MockWebSocket.new
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    expect(client.auth).not_to be_nil
    expect(client.auth).to respond_to(:authorize, :request_token, :create_token_request)
    close_client(client)
  end

  # UTS: realtime/unit/RTC13/push-attribute-0
  it 'RTC13 - Push Attribute' do
    mock_ws = UTS::MockWebSocket.new
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    expect(client.push).not_to be_nil
    expect(client.push).to respond_to(:admin)
    expect(client.push.admin).to respond_to(:publish, :device_registrations, :channel_subscriptions)
    close_client(client)
  end

  # UTS: realtime/unit/RTC17/client-id-attribute-0
  it 'RTC17 - ClientId Attribute' do
    # RTC17a - Returns auth clientId
    mock_ws = UTS::MockWebSocket.new
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', client_id: 'explicit-client-id', auto_connect: false)

    expect(client.client_id).to eq('explicit-client-id')
    expect(client.client_id).to eq(client.auth.client_id)
    close_client(client)
  end

  # UTS: realtime/unit/RTC1a/echo-messages-option-0
  it 'RTC1a - echoMessages Option' do
    # RTC1a_1 - echoMessages defaults to true
    mock_ws = UTS::MockWebSocket.new
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret')

    # Wait for connection attempt
    pending = mock_ws.await_connection_attempt

    # Check the connection URL query parameters
    expect(pending.url.query_params['echo']).to eq('true')
    close_client(client)

    # RTC1a_2 - echoMessages set to false
    mock_ws = UTS::MockWebSocket.new
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', echo_messages: false)

    # Wait for connection attempt
    pending = mock_ws.await_connection_attempt

    # Check the connection URL query parameters
    expect(pending.url.query_params['echo']).to eq('false')
    close_client(client)
  end

  # UTS: realtime/unit/RTC1b/auto-connect-option-0
  it 'RTC1b - autoConnect Option' do
    # RTC1b_1 - autoConnect defaults to true
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret')

    # Should immediately attempt connection (state may be connecting or already connected)
    await_state(client.connection, :connecting, :connected)

    # Wait for connection
    await_state(client.connection, :connected)

    expect(mock_ws.connect_attempts.length).to be >= 1
    close_client(client)

    # RTC1b_2 - autoConnect set to false
    mock_ws = UTS::MockWebSocket.new
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Should NOT attempt connection
    expect(client.connection.state).to eq(:initialized)
    expect(mock_ws.connect_attempts.length).to eq(0)

    # Should remain in initialized state until explicit connect: let pending async
    # work settle instead of sleeping
    process_pending_events
    expect(client.connection.state).to eq(:initialized)
    expect(mock_ws.connect_attempts.length).to eq(0)
    close_client(client)

    # RTC1b_3 - Explicit connect after autoConnect false
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    expect(client.connection.state).to eq(:initialized)

    # Explicit connect
    state_changes = record_state_changes(client.connection)
    in_background { client.connection.connect }

    # NOTE: the specification waits for the state to be CONNECTING. The mock answers at
    # once, so CONNECTING may already have given way to CONNECTED; the test waits for
    # CONNECTING to have been reached instead.
    await_condition('CONNECTING') { state_changes.any? { |change| change.current == :connecting } }

    # Wait for connection
    await_state(client.connection, :connected)

    expect(mock_ws.events.select { |e| e.type == :connection_attempt }.length).to eq(1)
    await_state(client.connection, :connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTC1c/recover-option-0
  it 'RTC1c - recover Option' do
    # RTC1c_1 - recover string sent in connection request
    mock_ws = UTS::MockWebSocket.new

    recovery_key = encode_recovery_key(
      connection_key: 'previous-connection-key',
      msg_serial: 5,
      channel_serials: { 'channel1' => 'serial1' }
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', recover: recovery_key)

    # Wait for connection attempt
    pending = mock_ws.await_connection_attempt

    # Check the connection URL query parameters
    expect(pending.url.query_params['recover']).to eq('previous-connection-key')
    close_client(client)

    # RTC1c_2 - recover option cleared after connection attempt (RTN16k)
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    recovery_key = encode_recovery_key(
      connection_key: 'previous-connection-key',
      msg_serial: 5,
      channel_serials: {}
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', recover: recovery_key)

    # Wait for connection
    await_state(client.connection, :connected)

    # Simulate disconnect and reconnect
    # NOTE: the client reconnects at once (RTN15a), so the test listens for the
    # DISCONNECTED and CONNECTED events before it disconnects.
    disconnected_events = []
    connected_events = []
    client.connection.once(:disconnected) { |change| disconnected_events << change }
    client.connection.once(:connected) { |change| connected_events << change }

    mock_ws.simulate_disconnect
    await_condition('a DISCONNECTED event') { disconnected_events.any? }

    mock_ws.on_connection_attempt = ->(conn) { conn.respond_with_success(connected_message) }
    await_condition('a CONNECTED event') { connected_events.any? }

    # Second connection should NOT include recover parameter
    # (RTN16k - recover is used only for initial connection)
    second_connect_url = mock_ws.connect_attempts[1].url
    expect(second_connect_url.query_params).not_to have_key('recover')
    close_client(client)

    # RTC1c_3 - Invalid recovery key handled gracefully
    mock_ws = UTS::MockWebSocket.new

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', recover: 'invalid-not-a-valid-recovery-key')

    # Wait for connection attempt (recovery key decoding failure is logged, not fatal)
    pending = mock_ws.await_connection_attempt

    # Connection should proceed without recover parameter
    expect(pending.url.query_params).not_to have_key('recover')
    close_client(client)
  end

  # UTS: realtime/unit/RTC1f/transport-params-option-0
  it 'RTC1f - transportParams Option' do
    # RTC1f_1 - transportParams included in connection URL
    mock_ws = UTS::MockWebSocket.new

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      transport_params: {
        'customParam' => 'customValue',
        'anotherParam' => '123'
      }
    )

    # Wait for connection attempt
    pending = mock_ws.await_connection_attempt

    # Check the connection URL query parameters
    expect(pending.url.query_params['customParam']).to eq('customValue')
    expect(pending.url.query_params['anotherParam']).to eq('123')
    close_client(client)

    # RTC1f_2 - transportParams with different value types (Stringifiable)
    mock_ws = UTS::MockWebSocket.new

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      transport_params: {
        'stringParam' => 'hello',
        'numberParam' => 42,
        'boolTrueParam' => true,
        'boolFalseParam' => false
      }
    )

    # Wait for connection attempt
    pending = mock_ws.await_connection_attempt

    # Check stringification of values (RTC1f)
    expect(pending.url.query_params['stringParam']).to eq('hello')
    expect(pending.url.query_params['numberParam']).to eq('42')
    expect(pending.url.query_params['boolTrueParam']).to eq('true')
    expect(pending.url.query_params['boolFalseParam']).to eq('false')
    close_client(client)

    # RTC1f1 - transportParams override library defaults
    mock_ws = UTS::MockWebSocket.new

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      transport_params: {
        'v' => '3', # Override protocol version
        'heartbeats' => 'false' # Override heartbeats
      }
    )

    # Wait for connection attempt
    pending = mock_ws.await_connection_attempt

    # User-specified values should override defaults
    expect(pending.url.query_params['v']).to eq('3')
    expect(pending.url.query_params['heartbeats']).to eq('false')
    close_client(client)
  end

  # UTS: realtime/unit/RTC15/connect-method-0
  it 'RTC15 - connect() Method' do
    # RTC15a - connect() calls Connection#connect
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    expect(client.connection.state).to eq(:initialized)

    # Call connect on client (should proxy to connection)
    state_changes = record_state_changes(client.connection)
    in_background { client.connect }

    # NOTE: the specification waits for the state to be CONNECTING. The mock answers at
    # once, so CONNECTING may already have given way to CONNECTED; the test waits for
    # CONNECTING to have been reached instead.
    await_condition('CONNECTING') { state_changes.any? { |change| change.current == :connecting } }

    # AWAIT client.connection.once(ConnectionEvent.connected)
    await_state(client.connection, :connected)
    await_state(client.connection, :connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTC16/close-method-0
  it 'RTC16 - close() Method' do
    # RTC16a - close() calls Connection#close
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret')

    # Wait for connection: AWAIT client.connection.once(ConnectionEvent.connected)
    await_state(client.connection, :connected)
    await_state(client.connection, :connected)

    # Configure mock to respond to CLOSE with CLOSED
    mock_ws.on_message_from_client = lambda do |msg|
      mock_ws.send_to_client(closed_message) if msg.action == :close
    end

    # Call close on client (should proxy to connection)
    in_background { client.close }

    await_state(client.connection, :closing, :closed)

    # AWAIT client.connection.once(ConnectionEvent.closed)
    await_state(client.connection, :closed)
    await_state(client.connection, :closed)
    close_client(client)
  end

  # NOTE: this test has no Test ID in the specification. It is "TLS Setting (RSC18) in
  # Realtime", under "Shared Options".
  it 'RSC18 - TLS Setting in Realtime' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    [true, false].each do |tls_setting|
      mock_ws.reset

      # Note: Basic auth requires TLS, so use token auth for tls: false
      client = if tls_setting
        realtime_client(mock_ws, key: 'appId.keyId:keySecret', tls: true)
      else
        realtime_client(mock_ws, token: 'test-token', tls: false)
      end

      await_state(client.connection, :connected)

      connect_url = mock_ws.last_connect_url
      if tls_setting
        expect(connect_url.scheme).to eq('wss')
      else
        expect(connect_url.scheme).to eq('ws')
      end

      # NOTE: the specification calls client.close() without waiting. close_client also
      # waits for CLOSED, answering the CLOSE, so the next round starts from a quiet mock.
      close_client(client)
    end
  end

  # NOTE: this test has no Test ID in the specification. It is "useBinaryProtocol in
  # Realtime", under "Shared Options", whose table gives RSC8 and TO3f for the option.
  it 'RSC8 - useBinaryProtocol in Realtime' do
    mock_ws = UTS::MockWebSocket.new

    [true, false].each do |use_binary|
      mock_ws.reset

      client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', use_binary_protocol: use_binary)

      pending = mock_ws.await_connection_attempt

      if use_binary
        expect(pending.url.query_params['format']).to eq('msgpack')
      else
        expect(pending.url.query_params['format']).to eq('json')
      end

      # NOTE: the specification calls client.close() without waiting. close_client also
      # waits for the client to close, so the next round starts from a quiet mock.
      close_client(client)
    end
  end

  # NOTE: this test has no Test ID in the specification, and names no spec point. It is
  # "Standard Query Parameters", under "Connection URL Query Parameters"; RTN2 defines
  # the parameters it checks.
  it 'RTN2 - Connection URL Query Parameters: Standard Query Parameters' do
    mock_ws = UTS::MockWebSocket.new

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret')

    pending = mock_ws.await_connection_attempt

    # Required parameters
    expect(pending.url.query_params).to have_key('v') # Protocol version
    expect(pending.url.query_params).to have_key('format') # msgpack or json
    expect(pending.url.query_params).to have_key('heartbeats') # RTN23b
    expect(pending.url.query_params).to have_key('echo')

    # Auth parameters (one of these depending on auth method)
    expect(pending.url.query_params.key?('key') || pending.url.query_params.key?('accessToken')).to be(true)
    close_client(client)
  end
end
