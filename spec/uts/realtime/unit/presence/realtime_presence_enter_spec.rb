# frozen_string_literal: true

# Derived from uts/realtime/unit/presence/realtime_presence_enter.md in ably/specification.
#
# Spec points: RTP4, RTP8, RTP8a-RTP8j, RTP9, RTP9a-RTP9e, RTP10, RTP10a-RTP10e, RTP14,
# RTP14a-RTP14d, RTP15, RTP15a-RTP15f, RTP16, RTP16a-RTP16c
#
# NOTE: several tests build their client with clientId "*". ably-ruby refuses a wildcard
# client_id in the client options with an ArgumentError, as RSA7c requires. The
# specification's note on wildcard clientIds allows for this: where a test only needs to
# act on behalf of other clientIds, it uses key auth without a clientId instead, which lets
# enter_client use any clientId. Each such test says so. RTP15c needs both enter() and
# enterClient() on one client, which no valid configuration allows, so it is translated as
# written and gated as a specification error.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/presence/realtime_presence_enter' do
  # TP2: a presence action as its number on the wire.
  def presence_action(name)
    %i[absent present enter leave update].index(name)
  end

  # A PresenceMessage as the server sends it, for a ProtocolMessage's +presence+ field.
  def wire_presence(action, **fields)
    { action: presence_action(action) }.merge(fields)
  end

  # UTS: realtime/unit/RTP8a/enter-sends-presence-enter-0
  it 'RTP8a, RTP8c - enter sends PRESENCE with ENTER action' do
    channel_name = "test-RTP8a-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-1') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.enter

    expect(captured_presence.length).to eq(1)
    expect(captured_presence[0].action).to eq(:presence)
    expect(captured_presence[0].channel).to eq(channel_name)
    expect(captured_presence[0].presence.length).to eq(1)
    expect(captured_presence[0].presence[0].action).to eq(presence_action(:enter))
    # RTP8c: clientId must NOT be present in the PresenceMessage
    expect(captured_presence[0].presence[0].client_id).to be_nil

    close_client(client)
  end

  # UTS: realtime/unit/RTP8e/enter-with-data-0
  it 'RTP8e - enter with data' do
    channel_name = "test-RTP8e-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-1') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.enter('hello world')

    expect(captured_presence.length).to eq(1)
    expect(captured_presence[0].presence[0].action).to eq(presence_action(:enter))
    expect(captured_presence[0].presence[0].data).to eq('hello world')

    close_client(client)
  end

  # UTS: realtime/unit/RTP8d/enter-implicitly-attaches-0
  it 'RTP8d - enter implicitly attaches channel' do
    channel_name = "test-RTP8d-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-1') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(channel.state).to eq(:initialized)

    # enter() on INITIALIZED channel triggers implicit attach
    channel.presence.enter

    expect(channel.state).to eq(:attached)

    close_client(client)
  end

  # UTS: realtime/unit/RTP8g/enter-detached-failed-errors-0
  it 'RTP8g - enter on DETACHED or FAILED channel errors' do
    channel_name = "test-RTP8g-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Respond with error to put channel in FAILED state
          mock_ws.send_to_client(
            action: :error,
            channel: channel_name,
            error: { code: 90_001, message: 'Channel failed' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Put channel into FAILED state
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException)
    expect(channel.state).to eq(:failed)

    # enter() on FAILED channel should error immediately
    error = nil
    expect { channel.presence.enter }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(error).not_to be_nil

    close_client(client)
  end

  # UTS: realtime/unit/RTP8j/enter-null-clientid-errors-0
  it 'RTP8j - enter with wildcard or null clientId errors' do
    channel_name = "test-RTP8j-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    # No clientId — anonymous client
    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # enter() without clientId should error
    error = nil
    expect { channel.presence.enter }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(error).not_to be_nil

    close_client(client)
  end

  # UTS: realtime/unit/RTP8j/enter-wildcard-clientid-errors-1
  it 'RTP8j - enter with wildcard clientId errors' do
    channel_name = "test-RTP8j-wild-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    # Wildcard clientId
    # NOTE: ably-ruby refuses clientId "*" in the client options (RSA7c). As the
    # specification's note on this test allows, the error is asserted at construction, and
    # the steps after it (connect, attach, enter) can't run.
    error = nil
    expect do
      realtime_client(mock_ws, key: 'fake.key:secret', client_id: '*', auto_connect: false)
    end.to raise_error(ArgumentError) { |e| error = e }

    expect(error).not_to be_nil
  end

  # UTS: realtime/unit/RTP8h/nack-presence-permission-denied-0
  it 'RTP8h - NACK for missing presence permission' do
    channel_name = "test-RTP8h-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          mock_ws.send_to_client(
            action: :nack,
            msg_serial: msg.msg_serial,
            count: 1,
            error: { code: 40_160, status_code: 401, message: 'Presence permission denied' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    error = nil
    expect { channel.presence.enter }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(error).not_to be_nil
    expect(error.code).to eq(40_160)

    close_client(client)
  end

  # UTS: realtime/unit/RTP9a/update-sends-presence-update-0
  it 'RTP9a, RTP9d - update sends PRESENCE with UPDATE action' do
    channel_name = "test-RTP9a-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-1') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.update('new-status')

    expect(captured_presence.length).to eq(1)
    expect(captured_presence[0].presence[0].action).to eq(presence_action(:update))
    expect(captured_presence[0].presence[0].data).to eq('new-status')
    expect(captured_presence[0].presence[0].client_id).to be_nil # RTP9d

    close_client(client)
  end

  # UTS: realtime/unit/RTP10a/leave-sends-presence-leave-0
  it 'RTP10a, RTP10c - leave sends PRESENCE with LEAVE action' do
    channel_name = "test-RTP10a-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-1') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.leave

    expect(captured_presence.length).to eq(1)
    expect(captured_presence[0].presence[0].action).to eq(presence_action(:leave))
    expect(captured_presence[0].presence[0].client_id).to be_nil # RTP10c

    close_client(client)
  end

  # UTS: realtime/unit/RTP10a/leave-with-data-1
  it 'RTP10a - leave with data updates the member data' do
    channel_name = "test-RTP10a-data-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.leave('goodbye')

    expect(captured_presence[0].presence[0].action).to eq(presence_action(:leave))
    expect(captured_presence[0].presence[0].data).to eq('goodbye')

    close_client(client)
  end

  # UTS: realtime/unit/RTP14a/enterclient-on-behalf-0
  it 'RTP14a - enterClient enters on behalf of another clientId' do
    channel_name = "test-RTP14a-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    # NOTE: clientId "*" in the specification. ably-ruby refuses it in the client options
    # (RSA7c), so as the specification's note suggests, this uses key auth without a clientId.
    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.enter_client('user-alice', 'alice-data')
    channel.presence.enter_client('user-bob', 'bob-data')

    expect(captured_presence.length).to eq(2)

    # First enter: user-alice
    expect(captured_presence[0].presence[0].action).to eq(presence_action(:enter))
    expect(captured_presence[0].presence[0].client_id).to eq('user-alice')
    expect(captured_presence[0].presence[0].data).to eq('alice-data')

    # Second enter: user-bob
    expect(captured_presence[1].presence[0].action).to eq(presence_action(:enter))
    expect(captured_presence[1].presence[0].client_id).to eq('user-bob')
    expect(captured_presence[1].presence[0].data).to eq('bob-data')

    close_client(client)
  end

  # UTS: realtime/unit/RTP15a/updateclient-leaveclient-0
  it 'RTP15a - updateClient and leaveClient' do
    channel_name = "test-RTP15a-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    # NOTE: clientId "*" in the specification. ably-ruby refuses it in the client options
    # (RSA7c), so as the specification's note suggests, this uses key auth without a clientId.
    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.enter_client('user-1', 'entered')
    channel.presence.update_client('user-1', 'updated')
    channel.presence.leave_client('user-1', 'leaving')

    expect(captured_presence.length).to eq(3)

    expect(captured_presence[0].presence[0].action).to eq(presence_action(:enter))
    expect(captured_presence[0].presence[0].client_id).to eq('user-1')
    expect(captured_presence[0].presence[0].data).to eq('entered')

    expect(captured_presence[1].presence[0].action).to eq(presence_action(:update))
    expect(captured_presence[1].presence[0].client_id).to eq('user-1')
    expect(captured_presence[1].presence[0].data).to eq('updated')

    expect(captured_presence[2].presence[0].action).to eq(presence_action(:leave))
    expect(captured_presence[2].presence[0].client_id).to eq('user-1')
    expect(captured_presence[2].presence[0].data).to eq('leaving')

    close_client(client)
  end

  # UTS: realtime/unit/RTP15e/enterclient-implicitly-attaches-0
  it 'RTP15e - enterClient implicitly attaches channel' do
    channel_name = "test-RTP15e-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    # NOTE: clientId "*" in the specification. ably-ruby refuses it in the client options
    # (RSA7c), so as the specification's note suggests, this uses key auth without a clientId.
    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(channel.state).to eq(:initialized)

    channel.presence.enter_client('user-1')

    expect(channel.state).to eq(:attached)

    close_client(client)
  end

  # UTS: realtime/unit/RTP15f/enterclient-mismatched-clientid-0
  it 'RTP15f - enterClient with mismatched clientId errors' do
    channel_name = "test-RTP15f-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    # Client has a specific (non-wildcard) clientId
    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # enterClient with a different clientId than the connection's clientId
    # NOTE: the specification allows the error to come from a client-side check or from a
    # server NACK. The mock sends no NACK, as written, so this expects the client-side check.
    error = nil
    expect do
      channel.presence.enter_client('other-client')
    end.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(error).not_to be_nil
    # Connection and channel remain available
    expect(client.connection.state).to eq(:connected)
    expect(channel.state).to eq(:attached)

    close_client(client)
  end

  # UTS: realtime/unit/RTP16a/presence-sent-when-attached-0
  it 'RTP16a - Presence message sent when channel is ATTACHED' do
    channel_name = "test-RTP16a-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.presence.enter

    # Message was sent immediately
    expect(captured_presence.length).to eq(1)

    close_client(client)
  end

  # UTS: realtime/unit/RTP16b/presence-queued-when-attaching-0
  it 'RTP16b - Presence message queued when channel is ATTACHING' do
    channel_name = "test-RTP16b-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Delay the ATTACHED response
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach but don't complete it
    in_background { channel.attach }
    await_state(channel, :attaching)
    await_condition('the ATTACH message') { mock_ws.messages_from_client.any? { |m| m.action == :attach } }

    # Queue presence while ATTACHING
    enter_future = in_background { channel.presence.enter }
    await_blocked(enter_future)

    # No messages sent yet
    expect(captured_presence.length).to eq(0)

    # Now complete the attach
    mock_ws.send_to_client(action: :attached, channel: channel_name)

    enter_future.value

    # Queued presence message was sent after attach completed
    expect(captured_presence.length).to eq(1)
    expect(captured_presence[0].presence[0].action).to eq(presence_action(:enter))

    close_client(client)
  end

  # UTS: realtime/unit/RTP16c/presence-errors-other-states-0
  it 'RTP16c - Presence message errors in other channel states',
     spec_error: 'a DETACHED in reply to ATTACH, while ATTACHING, moves the channel to SUSPENDED (RTL13b), not ' \
                 'DETACHED as the test asserts' do
    channel_name = "test-RTP16c-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :detached,
            channel: channel_name,
            error: { code: 90_001, message: 'Detached' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: 'my-client', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Put channel in DETACHED state
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException)
    expect(channel.state).to eq(:detached)

    error = nil
    expect { channel.presence.enter }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(error).not_to be_nil

    close_client(client)
  end

  # UTS: realtime/unit/RTP15c/enterclient-no-side-effects-0
  it 'RTP15c - enterClient has no side effects on normal enter',
     spec_error: 'needs one client whose enter() and enterClient(other) both succeed, which no clientId allows: ' \
                 '"*" is refused in ClientOptions (RSA7c), enter() with "*" or no clientId errors (RTP8j, as ' \
                 'enter-wildcard-clientid-errors-1 here asserts), and a concrete clientId fails RTP15f' do
    channel_name = "test-RTP15c-#{random_id}"

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-1') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name)
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    # Wildcard clientId to allow both enter() and enterClient() on the same connection.
    client = realtime_client(mock_ws, key: 'fake.key:secret', client_id: '*', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Normal enter for the wildcard client
    channel.presence.enter('main-client')

    # enterClient for a different user
    channel.presence.enter_client('other-user', 'other-data')

    # leaveClient for the other user
    channel.presence.leave_client('other-user')

    # Three presence messages sent: enter, enterClient, leaveClient
    expect(captured_presence.length).to eq(3)

    # The main client's enter is unaffected by the enterClient/leaveClient calls
    expect(captured_presence[0].presence[0].action).to eq(presence_action(:enter))
    expect(captured_presence[0].presence[0].data).to eq('main-client')
    expect(captured_presence[0].presence[0].client_id).to be_nil # Uses connection clientId

    expect(captured_presence[1].presence[0].action).to eq(presence_action(:enter))
    expect(captured_presence[1].presence[0].client_id).to eq('other-user')

    expect(captured_presence[2].presence[0].action).to eq(presence_action(:leave))
    expect(captured_presence[2].presence[0].client_id).to eq('other-user')

    close_client(client)
  end

  # UTS: realtime/unit/RTP4/bulk-enterclient-same-connection-0
  it 'RTP4 - 50 members via enterClient (same connection)' do
    channel_name = "test-RTP4-same-#{random_id}"
    member_count = 50

    captured_presence = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-1') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
        elsif msg.action == :presence
          captured_presence << msg
          mock_ws.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)

          # Server echoes back the ENTER as a PRESENCE event
          msg.presence.each_with_index do |p, idx|
            mock_ws.send_to_client(
              action: :presence,
              channel: channel_name,
              presence: [
                wire_presence(
                  :enter,
                  client_id: p.client_id,
                  connection_id: 'conn-1',
                  id: "conn-1:#{msg.msg_serial}:#{idx}",
                  timestamp: now_ms,
                  data: p.data
                )
              ]
            )
          end
        end
      end
    )

    # NOTE: clientId "*" in the specification. ably-ruby refuses it in the client options
    # (RSA7c), so as the specification's note suggests, this uses key auth without a clientId.
    client = realtime_client(mock_ws, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Track ENTER events received by subscriber
    received_enters = []
    channel.presence.subscribe(:enter) { |event| received_enters << event }

    # Enter 50 members
    (0...member_count).each do |i|
      channel.presence.enter_client("user-#{i}", "data-#{i}")
    end

    # Send a complete SYNC with all 50 members as PRESENT
    sync_members = (0...member_count).map do |i|
      wire_presence(
        :present,
        client_id: "user-#{i}",
        connection_id: 'conn-1',
        id: "conn-1:#{i}:0",
        timestamp: now_ms,
        data: "data-#{i}"
      )
    end

    mock_ws.send_to_client(
      action: :sync,
      channel: channel_name,
      channel_serial: 'seq1:',
      presence: sync_members
    )

    # Get all members after sync
    members = channel.presence.get
    process_pending_events

    # All 50 members entered
    expect(captured_presence.length).to eq(member_count)

    # All 50 ENTER events received by subscriber
    expect(received_enters.length).to eq(member_count)

    # All 50 members present after sync
    expect(members.length).to eq(member_count)

    # Verify each member exists with correct data
    (0...member_count).each do |i|
      member = members.find { |m| m.client_id == "user-#{i}" }
      expect(member).not_to be_nil
      expect(member.data).to eq("data-#{i}")
    end

    close_client(client)
  end

  # UTS: realtime/unit/RTP4/bulk-enterclient-diff-connections-1
  it 'RTP4 - 50 members via enterClient (different connections)' do
    channel_name = "test-RTP4-diff-#{random_id}"
    member_count = 50

    # --- Connection A: the entering client ---
    captured_presence_a = []
    mock_ws_a = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-A') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws_a.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
        elsif msg.action == :presence
          captured_presence_a << msg
          mock_ws_a.send_to_client(action: :ack, msg_serial: msg.msg_serial, count: 1)
        end
      end
    )

    # --- Connection B: the observing client ---
    mock_ws_b = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(action: :connected, connection_id: 'conn-B') },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws_b.send_to_client(action: :attached, channel: channel_name, flags: attach_flags(:has_presence))
        end
      end
    )

    # NOTE: clientId "*" for client A in the specification. ably-ruby refuses it in the client
    # options (RSA7c), so as the specification's note suggests, this uses key auth without a
    # clientId.
    client_a = realtime_client(mock_ws_a, key: 'fake.key:secret', auto_connect: false)
    client_b = realtime_client(mock_ws_b, key: 'fake.key:secret', auto_connect: false)
    channel_a = client_a.channels.get(channel_name)
    channel_b = client_b.channels.get(channel_name)

    # Connect and attach both clients
    in_background { client_a.connect }
    await_state(client_a.connection, :connected)
    channel_a.attach

    in_background { client_b.connect }
    await_state(client_b.connection, :connected)
    channel_b.attach

    # Subscribe on client B to observe remote presence events
    received_enters_b = []
    channel_b.presence.subscribe(:enter) { |event| received_enters_b << event }

    # Client A enters 50 members
    (0...member_count).each do |i|
      channel_a.presence.enter_client("user-#{i}", "data-#{i}")
    end

    # Server delivers those ENTER events to client B as PRESENCE messages
    # (In real Ably, the server broadcasts to all connections on the channel)
    (0...member_count).each do |i|
      mock_ws_b.send_to_client(
        action: :presence,
        channel: channel_name,
        presence: [
          wire_presence(
            :enter,
            client_id: "user-#{i}",
            connection_id: 'conn-A',
            id: "conn-A:#{i}:0",
            timestamp: now_ms,
            data: "data-#{i}"
          )
        ]
      )
    end

    # Server sends a SYNC to client B with all 50 members
    sync_members = (0...member_count).map do |i|
      wire_presence(
        :present,
        client_id: "user-#{i}",
        connection_id: 'conn-A',
        id: "conn-A:#{i}:0",
        timestamp: now_ms,
        data: "data-#{i}"
      )
    end

    mock_ws_b.send_to_client(
      action: :sync,
      channel: channel_name,
      channel_serial: 'seq1:',
      presence: sync_members
    )

    # Client B gets all members
    members = channel_b.presence.get
    process_pending_events

    # Client A sent all 50 presence messages
    expect(captured_presence_a.length).to eq(member_count)

    # Client B received all 50 ENTER events
    expect(received_enters_b.length).to eq(member_count)

    # All 50 members present via get() on client B
    expect(members.length).to eq(member_count)

    # Verify each member has correct data and connectionId from conn-A
    (0...member_count).each do |i|
      member = members.find { |m| m.client_id == "user-#{i}" }
      expect(member).not_to be_nil
      expect(member.data).to eq("data-#{i}")
      expect(member.connection_id).to eq('conn-A')
    end

    close_client(client_a)
    close_client(client_b)
  end
end
