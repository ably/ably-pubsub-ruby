# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/connection_recovery_test.md in ably/specification.
#
# Spec points: RTN16d, RTN16f, RTN16f1, RTN16g, RTN16g1, RTN16g2, RTN16g3, RTN16i, RTN16j, RTN16k, RTN16l

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/connection_recovery' do
  # The specifications call channel.attach() without awaiting it and then send ATTACHED
  # themselves. Here attach runs on another thread, so the test first waits until the client
  # has sent its ATTACH, so ATTACHED can't arrive before it. Returns the ATTACH messages sent
  # for +channel_name+.
  def await_attach_sent(mock_ws, channel_name)
    await_condition("an ATTACH for #{channel_name}") do
      sent = mock_ws.messages_from_client.select { |msg| msg.action == :attach && msg.channel == channel_name }
      sent unless sent.empty?
    end
  end

  # UTS: realtime/unit/RTN16g/recovery-key-structure-0
  it 'RTN16g, RTN16g1 - createRecoveryKey returns string with connectionKey, msgSerial, and channel/channelSerial pairs' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'connection-1',
          connection_key: 'key-abc-123',
          connection_details: { connection_key: 'key-abc-123', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
        )
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Connect
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Get the WebSocket connection for sending mock responses
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data

    # Get two channels and simulate attaching them (including one with unicode name)
    channel_a = client.channels.get('channel-alpha')
    channel_b = client.channels.get('channel-éàü-世界')

    # Attach channel_a
    in_background { channel_a.attach }
    await_attach_sent(mock_ws, 'channel-alpha')
    ws_connection.send_to_client(action: :attached, channel: 'channel-alpha', channel_serial: 'serial-a-001')
    await_state(channel_a, :attached)

    # Attach channel_b (unicode name)
    in_background { channel_b.attach }
    await_attach_sent(mock_ws, 'channel-éàü-世界')
    ws_connection.send_to_client(action: :attached, channel: 'channel-éàü-世界', channel_serial: 'serial-b-002')
    await_state(channel_b, :attached)

    # Create recovery key
    recovery_key_string = client.connection.create_recovery_key

    # Recovery key is not null
    expect(recovery_key_string).not_to be_nil

    # Deserialize the recovery key (JSON format per ably-js reference)
    recovery_key = JSON.parse(recovery_key_string)

    # Contains connectionKey
    expect(recovery_key['connectionKey']).to eq('key-abc-123')

    # Contains msgSerial (starts at 0 since no messages were sent)
    expect(recovery_key['msgSerial']).to eq(0)

    # Contains channelSerials map with both channels
    expect(recovery_key['channelSerials']).not_to be_nil
    expect(recovery_key['channelSerials']['channel-alpha']).to eq('serial-a-001')

    # RTN16g1: Unicode channel name is correctly encoded in the serialized key
    expect(recovery_key['channelSerials']['channel-éàü-世界']).to eq('serial-b-002')

    # Verify round-trip: re-serializing and deserializing preserves the unicode name
    re_serialized = JSON.generate(recovery_key)
    re_parsed = JSON.parse(re_serialized)
    expect(re_parsed['channelSerials']['channel-éàü-世界']).to eq('serial-b-002')

    close_client(client)
  end

  # UTS: realtime/unit/RTN16g3/recovery-key-null-inactive-0
  it 'RTN16g3 - createRecoveryKey returns null in inactive states and before first connect',
     spec_error: "mock_ws_suspended's handler tests connection_attempt_count, which only the first mock " \
                 'increments, so it stays 1: every attempt succeeds and the connection never becomes SUSPENDED' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'connection-1',
          connection_key: 'key-1',
          connection_details: { connection_key: 'key-1', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
        )
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Before connecting (INITIALIZED state, no connectionKey)
    expect(client.connection.create_recovery_key).to be_nil

    # Connect and verify recovery key is available when CONNECTED
    in_background { client.connect }
    await_state(client.connection, :connected)
    expect(client.connection.create_recovery_key).not_to be_nil

    # Transition to CLOSING then CLOSED
    in_background { client.connection.close }
    await_state(client.connection, :closing)
    expect(client.connection.create_recovery_key).to be_nil

    # NOTE: nothing in the specification answers the client's CLOSE, so CLOSED would only come
    # from realtimeRequestTimeout (RTN12b). close_client answers it with CLOSED, as a server would.
    close_client(client)
    await_state(client.connection, :closed)
    expect(client.connection.create_recovery_key).to be_nil

    # All null cases verified inline above.
    # For the FAILED state (null) and the SUSPENDED state (retained key), create
    # separate clients to test:

    # --- Test FAILED state ---
    mock_ws_failed = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'conn-f',
          connection_key: 'key-f',
          connection_details: { connection_key: 'key-f', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
        )
      end
    )

    client_failed = realtime_client(mock_ws_failed, key: 'appId.keyId:keySecret', auto_connect: false)
    in_background { client_failed.connect }
    await_state(client_failed.connection, :connected)

    # Trigger FAILED via fatal ERROR
    ws_conn = mock_ws_failed.events.find { |e| e.type == :connection_success }.data
    ws_conn.send_to_client_and_close(
      action: :error,
      error: { code: 50_000, status_code: 500, message: 'Fatal error' }
    )
    await_state(client_failed.connection, :failed)
    expect(client_failed.connection.create_recovery_key).to be_nil

    # --- Test SUSPENDED state ---
    mock_ws_suspended = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        # All connections fail after initial, to force SUSPENDED
        if connection_attempt_count == 1
          conn.respond_with_success
          conn.send_to_client(
            action: :connected,
            connection_id: 'conn-s',
            connection_key: 'key-s',
            connection_details: { connection_key: 'key-s', max_idle_interval: 15_000, connection_state_ttl: 2000 }
          )
        else
          conn.respond_with_refused
        end
      end
    )

    client_suspended = realtime_client(
      mock_ws_suspended,
      key: 'appId.keyId:keySecret',
      disconnected_retry_timeout: 0.5,
      auto_connect: false,
      fallback_hosts: []
    )

    enable_fake_timers

    in_background { client_suspended.connect }
    await_state(client_suspended.connection, :connected)

    ws_conn_s = mock_ws_suspended.events.find { |e| e.type == :connection_success }.data
    ws_conn_s.simulate_disconnect

    # Advance time until SUSPENDED (connectionStateTtl expires)
    10.times do
      advance_time(1500)
      break if client_suspended.connection.state == :suspended
    end

    await_state(client_suspended.connection, :suspended)
    # RTN8d/RTN9d: connectionKey is retained, so the connection is still
    # recoverable while suspended and createRecoveryKey() returns a key.
    expect(client_suspended.connection.create_recovery_key).not_to be_nil

    close_client(client_suspended)
  end

  # UTS: realtime/unit/RTN16k/recover-query-param-0
  it 'RTN16k - recover option adds recover query param to WebSocket URL' do
    connection_attempt_count = 0
    captured_connection_attempts = []

    # Construct a valid recoveryKey
    recovery_key = JSON.generate(
      'connectionKey' => 'recovered-key-xyz',
      'msgSerial' => 5,
      'channelSerials' => {}
    )

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        captured_connection_attempts << conn
        conn.respond_with_success

        if connection_attempt_count == 1
          # First connection: successful recovery (same connectionId as implied by recoveryKey)
          conn.send_to_client(
            action: :connected,
            connection_id: 'recovered-conn-id',
            connection_key: 'new-key-after-recovery',
            connection_details: {
              connection_key: 'new-key-after-recovery',
              max_idle_interval: 15_000,
              connection_state_ttl: 120_000
            }
          )
        else
          # Subsequent connection: resume after disconnect
          conn.send_to_client(
            action: :connected,
            connection_id: 'recovered-conn-id',
            connection_key: 'resumed-key',
            connection_details: { connection_key: 'resumed-key', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', recover: recovery_key, auto_connect: false)

    # Connect - should use recover param
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Simulate disconnect and reconnection
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data
    ws_connection.simulate_disconnect

    # Wait for resume reconnection
    await_state(client.connection, :connected, timeout: 5)

    # First connection attempt includes recover param with connectionKey from recoveryKey
    expect(captured_connection_attempts[0].url.query_params['recover']).to eq('recovered-key-xyz')

    # First connection attempt does NOT include resume param
    expect(captured_connection_attempts[0].url.query_params).not_to include('resume')

    # Second connection attempt uses resume (not recover) since client is now connected
    expect(captured_connection_attempts[1].url.query_params['resume']).to eq('new-key-after-recovery')
    expect(captured_connection_attempts[1].url.query_params).not_to include('recover')

    close_client(client)
  end

  # UTS: realtime/unit/RTN16f/recover-initializes-msgserial-0
  it 'RTN16f - recover option initializes msgSerial from recoveryKey' do
    connection_attempt_count = 0
    _captured_messages = []

    # Construct a recoveryKey with msgSerial of 42
    recovery_key = JSON.generate(
      'connectionKey' => 'old-key',
      'msgSerial' => 42,
      'channelSerials' => {
        'test-channel' => 'ch-serial-1'
      }
    )

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success

        if connection_attempt_count == 1
          # Successful recovery
          conn.send_to_client(
            action: :connected,
            connection_id: 'recovered-conn',
            connection_key: 'new-key',
            connection_details: { connection_key: 'new-key', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', recover: recovery_key, auto_connect: false)

    # Connect with recovery
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Get WebSocket connection reference
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data

    # Attach the recovered channel
    channel = client.channels.get('test-channel')
    in_background { channel.attach }
    await_attach_sent(mock_ws, 'test-channel')
    ws_connection.send_to_client(action: :attached, channel: 'test-channel', channel_serial: 'ch-serial-updated')
    await_state(channel, :attached)

    # Publish a message - the msgSerial should start from the recovered value (42)
    in_background { channel.publish('event', 'data') }

    # Capture the MESSAGE frame sent by the client
    # NOTE: the specification filters mock_ws.events on a "ws_frame" type with a
    # "client_to_server" direction, which mock_websocket.md doesn't define. Read as its
    # MESSAGE_FROM_CLIENT events. Publish runs on another thread, so the test waits for the frame.
    message_frame = await_condition('a MESSAGE from the client') do
      sent_frames = mock_ws.events.select { |e| e.type == :message_from_client }.map(&:data)
      sent_frames.find { |f| f.action == :message }
    end

    # ACK the message
    ws_connection.send_to_client(action: :ack, msg_serial: 42, count: 1)

    # The first message published uses msgSerial from the recoveryKey
    expect(message_frame).not_to be_nil
    expect(message_frame.msg_serial).to eq(42)

    close_client(client)
  end

  # UTS: realtime/unit/RTN16f1/malformed-recovery-key-0
  it 'RTN16f1 - Malformed recoveryKey logs error and connects normally' do
    connection_attempt_count = 0
    captured_connection_attempts = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        captured_connection_attempts << conn
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'fresh-conn',
          connection_key: 'fresh-key',
          connection_details: { connection_key: 'fresh-key', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
        )
      end
    )

    # Use a malformed (non-JSON) recover string
    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      recover: 'this-is-not-valid-json!!!',
      auto_connect: false
    )

    # Connect - should proceed as a normal connection (no recover param)
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Connection succeeded normally
    expect(client.connection.state).to eq(:connected)
    expect(client.connection.id).to eq('fresh-conn')
    expect(client.connection.key).to eq('fresh-key')

    # No recover param was sent (malformed key was rejected)
    expect(captured_connection_attempts[0].url.query_params).not_to include('recover')

    # Also no resume param (this is a fresh connection)
    expect(captured_connection_attempts[0].url.query_params).not_to include('resume')

    # Only one connection attempt (normal connection, no retries)
    expect(connection_attempt_count).to eq(1)

    # NOTE: the specification's implementation note asks for the logged error to be checked
    # too, but its pseudocode doesn't, so neither does this test.

    close_client(client)
  end

  # UTS: realtime/unit/RTN16j/recover-channel-serials-0
  it 'RTN16j - recover option instantiates channels from recoveryKey with correct channelSerials' do
    connection_attempt_count = 0

    # Construct a recoveryKey with multiple channels
    recovery_key = JSON.generate(
      'connectionKey' => 'old-key-abc',
      'msgSerial' => 10,
      'channelSerials' => {
        'channel-one' => 'serial-1-abc',
        'channel-two' => 'serial-2-def',
        'channel-üñîçöðé' => 'serial-3-unicode'
      }
    )

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success
        conn.send_to_client(
          action: :connected,
          connection_id: 'recovered-conn',
          connection_key: 'new-key',
          connection_details: { connection_key: 'new-key', max_idle_interval: 15_000, connection_state_ttl: 120_000 }
        )
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', recover: recovery_key, auto_connect: false)

    # Connect with recovery
    in_background { client.connect }
    await_state(client.connection, :connected)

    # RTN16j: Channels from the recoveryKey are instantiated
    channel_one = client.channels.get('channel-one')
    channel_two = client.channels.get('channel-two')
    channel_unicode = client.channels.get('channel-üñîçöðé')

    # Each channel has its channelSerial set from the recoveryKey
    expect(channel_one.properties.channel_serial).to eq('serial-1-abc')
    expect(channel_two.properties.channel_serial).to eq('serial-2-def')
    expect(channel_unicode.properties.channel_serial).to eq('serial-3-unicode')

    # RTN16i: Channels are NOT automatically attached — the user must explicitly attach them.
    # They should be in INITIALIZED state (the library instantiated them but didn't attach).
    expect(channel_one.state).to eq(:initialized)
    expect(channel_two.state).to eq(:initialized)
    expect(channel_unicode.state).to eq(:initialized)

    # When the user attaches, the ATTACH message should include the channelSerial
    # (this enables the server to resume the channel from the correct point)
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data

    in_background { channel_one.attach }

    # Capture the ATTACH frame sent by the client
    # NOTE: the specification filters mock_ws.events on a "ws_frame" type with a
    # "client_to_server" direction, which mock_websocket.md doesn't define. Read as the
    # messages from the client. Attach runs on another thread, so the test waits for the frame.
    sent_frames = await_attach_sent(mock_ws, 'channel-one')
    expect(sent_frames.length).to eq(1)
    expect(sent_frames[0].channel_serial).to eq('serial-1-abc')

    # Complete the attachment
    ws_connection.send_to_client(action: :attached, channel: 'channel-one', channel_serial: 'serial-1-abc-updated')
    await_state(channel_one, :attached)

    close_client(client)
  end
end
