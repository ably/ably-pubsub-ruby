# frozen_string_literal: true

# Derived from uts/realtime/unit/auth/realtime_authorize.md in ably/specification.
#
# Spec points: RTC8, RTC8a, RTC8a1, RTC8a2, RTC8a3, RTC8b, RTC8b1, RTC8c
#
# The specification's mock_ws.on_client_message(handler) replaces the mock's
# on_message_from_client handler. client.auth.authorize blocks until the AUTH exchange
# completes, or the new connection is CONNECTED, so it is called directly when the mock's
# handler answers at once, and in the background when the test answers it itself.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/auth/realtime_authorize' do
  # A CONNECTED message with the given connection id and key.
  def connected_reply(connection_id: 'connection-id', connection_key: 'connection-key', max_idle_interval: 15_000,
                      connection_state_ttl: 120_000)
    {
      action: :connected,
      connection_id: connection_id,
      connection_key: connection_key,
      connection_details: {
        connection_key: connection_key,
        max_idle_interval: max_idle_interval,
        connection_state_ttl: connection_state_ttl
      }
    }
  end

  # UTS: realtime/unit/RTC8a/authorize-connected-sends-auth-0
  it 'RTC8a - authorize() on CONNECTED sends AUTH protocol message' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    captured_auth_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Track state changes during reauth
    state_changes = []
    client.connection.on { |change| state_changes << change }

    # When client sends AUTH, record it and respond with new CONNECTED
    mock_ws.on_message_from_client = lambda do |msg|
      if msg.action == :auth
        captured_auth_messages << msg
        mock_ws.active_connection.send_to_client(connected_reply(connection_key: 'connection-key-2'))
      end
    end

    token_details = client.auth.authorize
    # NOTE: listeners run on the dispatch thread; let them run before reading state_changes.
    process_pending_events

    # authCallback was called twice (initial connect + authorize)
    expect(auth_callback_count).to eq(2)

    # An AUTH protocol message was sent
    expect(captured_auth_messages.length).to eq(1)

    # AUTH message contains the new token
    expect(captured_auth_messages[0].auth).not_to be_nil
    expect(captured_auth_messages[0].auth.access_token).to eq('token-2')

    # authorize() resolved with the new token
    expect(token_details.token).to eq('token-2')

    # UPDATE events are emitted but are not state transitions (current == previous == connected)
    state_transitions = state_changes.reject { |c| c.current == c.previous }
    expect(state_transitions.length).to eq(0)
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTC8a1/successful-reauth-update-event-0
  it 'RTC8a1 - Successful reauth emits UPDATE event' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply(connection_id: 'connection-id-1', connection_key: 'connection-key-1'))
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Track events
    update_events = []
    connected_events = []
    state_changes = []

    client.connection.on(:update) { |change| update_events << change }
    client.connection.on(:connected) { |change| connected_events << change }
    client.connection.on { |change| state_changes << change }

    # When client sends AUTH, respond with new CONNECTED (updated details)
    mock_ws.on_message_from_client = lambda do |msg|
      if msg.action == :auth
        mock_ws.active_connection.send_to_client(
          connected_reply(
            connection_id: 'connection-id-2',
            connection_key: 'connection-key-2',
            max_idle_interval: 20_000,
            connection_state_ttl: 180_000
          )
        )
      end
    end

    client.auth.authorize
    # NOTE: listeners run on the dispatch thread; let them run before reading what they recorded.
    process_pending_events

    # UPDATE event was emitted
    expect(update_events.length).to eq(1)
    expect(update_events[0].previous).to eq(:connected)
    expect(update_events[0].current).to eq(:connected)

    # No additional CONNECTED state event was emitted
    expect(connected_events.length).to eq(0)

    # UPDATE events are emitted but are not state transitions (current == previous == connected)
    state_transitions = state_changes.reject { |c| c.current == c.previous }
    expect(state_transitions.length).to eq(0)

    # Connection details were updated (RTN21)
    # NOTE: the specification itself says whether connection.id is updated from the reauth
    # CONNECTED message is implementation-dependent, and asserts it anyway; RTN21 and RTN24
    # only require connectionDetails (so connection.key) to be updated.
    expect(client.connection.id).to eq('connection-id-2')
    expect(client.connection.key).to eq('connection-key-2')
    close_client(client)
  end

  # UTS: realtime/unit/RTC8a1/capability-downgrade-channel-failed-1
  it 'RTC8a1 - Capability downgrade causes channel FAILED' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Attach a channel
    channel = client.channels.get('private-channel')

    mock_ws.on_message_from_client = lambda do |msg|
      if msg.action == :attach && msg.channel == 'private-channel'
        mock_ws.active_connection.send_to_client(action: :attached, channel: 'private-channel', flags: 0)
      end
    end

    channel.attach
    await_state(channel, :attached)

    # Track channel state changes
    channel_state_changes = []
    channel.on { |change| channel_state_changes << change }

    # When client sends AUTH, respond with CONNECTED then channel-level ERROR
    mock_ws.on_message_from_client = lambda do |msg|
      if msg.action == :auth
        # Reauth succeeds at connection level
        mock_ws.active_connection.send_to_client(connected_reply(connection_key: 'connection-key-2'))
        # Then server sends channel-level ERROR (capability downgrade). The mock delivers
        # frames to the client in order, so the ERROR follows the processed CONNECTED.
        mock_ws.active_connection.send_to_client(
          action: :error,
          channel: 'private-channel',
          error: { code: 40160, status_code: 401, message: 'Channel denied access based on given capability' }
        )
      end
    end

    # Call authorize (to downgrade capabilities)
    client.auth.authorize
    await_state(channel, :failed)

    # Channel entered FAILED state
    expect(channel.state).to eq(:failed)

    # Channel state change event includes the error reason
    failed_changes = channel_state_changes.select { |c| c.current == :failed }
    expect(failed_changes.length).to eq(1)
    expect(failed_changes[0].reason).not_to be_nil
    expect(failed_changes[0].reason.code).to eq(40160)
    expect(failed_changes[0].reason.status_code).to eq(401)

    # Connection remains CONNECTED (channel-level ERROR doesn't close connection)
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end

  # UTS: realtime/unit/RTC8a2/failed-reauth-connection-failed-0
  it 'RTC8a2 - Failed reauth transitions connection to FAILED' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Track state changes
    state_changes = []
    client.connection.on { |change| state_changes << change }

    # When client sends AUTH, respond with connection-level ERROR (incompatible clientId)
    mock_ws.on_message_from_client = lambda do |msg|
      if msg.action == :auth
        mock_ws.active_connection.send_to_client_and_close(
          action: :error,
          error: { code: 40012, status_code: 400, message: 'Incompatible clientId' }
        )
      end
    end

    expect { client.auth.authorize }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40012)
    }
    # NOTE: listeners run on the dispatch thread; let them run before reading state_changes.
    process_pending_events

    # Connection transitioned to FAILED
    expect(client.connection.state).to eq(:failed)

    # Error reason is set on the connection
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(40012)

    # State changes include FAILED
    expect(state_changes.map(&:current)).to contain_in_order(:failed)
    close_client(client)
  end

  # UTS: realtime/unit/RTC8a3/authorize-completes-after-response-0
  it 'RTC8a3 - authorize() completes only after server response' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start authorize — do NOT await
    authorize_completed = false
    authorize_future = in_background do
      result = client.auth.authorize
      authorize_completed = true
      result
    end

    # Wait for the client to send the AUTH message (confirms token was obtained
    # and AUTH was sent, but server hasn't responded yet)
    mock_ws.await_next_message_from_client(action: :auth)

    # authorize() should NOT have completed yet (server hasn't responded)
    expect(authorize_completed).to be(false)

    # Now send the server response
    mock_ws.active_connection.send_to_client(connected_reply(connection_key: 'connection-key-2'))

    # Now await completion
    token_details = authorize_future.value

    # authorize() completed after server response
    expect(authorize_completed).to be(true)
    expect(token_details.token).to eq('token-2')
    close_client(client)
  end

  # UTS: realtime/unit/RTC8b/authorize-connecting-halts-attempt-0
  it 'RTC8b - authorize() while CONNECTING halts current attempt' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    captured_ws_urls = []
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        captured_ws_urls << conn.url

        if connection_attempt_count == 1
          # First attempt: respond with success but delay CONNECTED
          # (simulating CONNECTING state)
          conn.respond_with_success
          # Don't send CONNECTED — client stays in CONNECTING
        else
          # Second attempt (after authorize): complete normally
          conn.respond_with_success
          conn.send_to_client(connected_reply)
        end
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    # Start connection — will enter CONNECTING
    in_background { client.connect }
    await_state(client.connection, :connecting)

    # Call authorize while CONNECTING
    token_details = client.auth.authorize

    # authorize() completed successfully
    expect(token_details.token).to eq('token-2')

    # Connection is now CONNECTED
    expect(client.connection.state).to eq(:connected)

    # authCallback was called twice (initial + authorize)
    expect(auth_callback_count).to eq(2)

    # Two connection attempts were made
    expect(connection_attempt_count).to eq(2)

    # Second attempt used the new token
    expect(captured_ws_urls[1].query_params['accessToken']).to eq('token-2')
    close_client(client)
  end

  # UTS: realtime/unit/RTC8b1/authorize-connecting-fails-on-failed-0
  it 'RTC8b1 - authorize() while CONNECTING fails on FAILED state' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        if connection_attempt_count == 1
          # First attempt: keep in CONNECTING
          conn.respond_with_success
        else
          # Second attempt (after authorize): fail with fatal error
          conn.respond_with_success
          conn.send_to_client_and_close(
            action: :error,
            error: { code: 40101, status_code: 401, message: 'Invalid credentials' }
          )
        end
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    in_background { client.connect }
    await_state(client.connection, :connecting)

    # Call authorize while CONNECTING — should fail
    expect { client.auth.authorize }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40101)
    }

    # Connection is in FAILED state
    expect(client.connection.state).to eq(:failed)
    close_client(client)
  end

  # UTS: realtime/unit/RTC8c/authorize-disconnected-initiates-connection-0
  # NOTE: titled for DISCONNECTED, but the client is INITIALIZED, a state RTC8c does not
  # list (ably/specification#576). ably-ruby connects from INITIALIZED too, so it passes.
  it 'RTC8c - authorize() from DISCONNECTED initiates connection' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    captured_ws_urls = []
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        captured_ws_urls << conn.url
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end
    )

    # Client starts in INITIALIZED (autoConnect: false, connect() not called)
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    # Verify client is not connected
    expect(client.connection.state).to eq(:initialized)

    # Track state changes
    state_changes = []
    client.connection.on { |change| state_changes << change.current }

    # Call authorize from non-connected state
    token_details = client.auth.authorize
    # NOTE: listeners run on the dispatch thread; let them run before reading state_changes.
    process_pending_events

    # authorize() completed successfully
    expect(token_details.token).to eq('token-1')

    # Connection is now CONNECTED
    expect(client.connection.state).to eq(:connected)

    # State transitions included CONNECTING
    expect(state_changes).to contain_in_order(:connecting, :connected)

    # Connection used the token from authorize
    expect(captured_ws_urls[0].query_params['accessToken']).to eq('token-1')
    close_client(client)
  end

  # UTS: realtime/unit/RTC8c/authorize-failed-initiates-connection-1
  it 'RTC8c - authorize() from FAILED initiates connection' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    captured_ws_urls = []
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        captured_ws_urls << conn.url
        conn.respond_with_success

        if connection_attempt_count == 1
          # First attempt: fail with fatal error
          conn.send_to_client_and_close(
            action: :error,
            error: { code: 40101, status_code: 401, message: 'Invalid credentials' }
          )
        else
          # Second attempt (after authorize): succeed
          conn.send_to_client(connected_reply)
        end
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    # Connect — will fail
    in_background { client.connect }
    await_state(client.connection, :failed)

    # Track state changes from FAILED onwards
    state_changes = []
    client.connection.on { |change| state_changes << change.current }

    # Call authorize from FAILED state
    token_details = client.auth.authorize
    # NOTE: listeners run on the dispatch thread; let them run before reading state_changes.
    process_pending_events

    # authorize() completed successfully
    expect(token_details.token).to eq('token-2')

    # Connection recovered to CONNECTED
    expect(client.connection.state).to eq(:connected)

    # State transitions went through CONNECTING
    expect(state_changes).to contain_in_order(:connecting, :connected)

    # Second connection used the new token
    expect(captured_ws_urls[1].query_params['accessToken']).to eq('token-2')
    close_client(client)
  end

  # UTS: realtime/unit/RTC8c/authorize-closed-initiates-connection-2
  it 'RTC8c - authorize() from CLOSED initiates connection' do
    auth_callback_count = 0

    auth_callback = lambda do |_params|
      auth_callback_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{auth_callback_count}", expires: now_ms + 3_600_000)
    end

    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success
        conn.send_to_client(
          connected_reply(
            connection_id: "connection-id-#{connection_attempt_count}",
            connection_key: "connection-key-#{connection_attempt_count}"
          )
        )
      end
    )
    client = realtime_client(mock_ws, auth_callback: auth_callback, auto_connect: false)

    # Connect, then close
    in_background { client.connect }
    await_state(client.connection, :connected)

    # NOTE: the specification calls client.close() and waits for CLOSED, but its mock never
    # answers the CLOSE, so the client would only reach CLOSED after its own
    # realtimeRequestTimeout (RTN12b), longer than any await allows. close_client closes and
    # waits for CLOSED with the mock answering the CLOSE as a server would.
    close_client(client)
    expect(client.connection.state).to eq(:closed)

    # Call authorize from CLOSED state
    token_details = client.auth.authorize

    # authorize() completed successfully
    expect(token_details.token).to eq('token-2')

    # Connection is now CONNECTED again
    expect(client.connection.state).to eq(:connected)
    close_client(client)
  end
end
