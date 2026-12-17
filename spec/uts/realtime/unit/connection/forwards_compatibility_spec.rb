# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/forwards_compatibility_test.md in ably/specification.
#
# Spec points: RTF1, RSF1

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/forwards_compatibility' do
  def connected_mock_websocket
    UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(
          action: :connected,
          connection_id: 'connection-id',
          connection_key: 'connection-key',
          connection_details: {
            connection_key: 'connection-key',
            max_idle_interval: 15_000,
            connection_state_ttl: 120_000
          }
        )
      end
    )
  end

  # UTS: realtime/unit/RTF1/unrecognised-attributes-ignored-0
  it 'RTF1 - ProtocolMessage with unrecognised attributes is deserialized without error' do
    channel_name = "test-RTF1-extra-attrs-#{random_id}"
    received_messages = []

    mock_ws = connected_mock_websocket

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel = client.channels.get(channel_name)
    # NOTE: subscribe and attach both block until the channel is attached, and the test
    # answers the ATTACH itself, so both run in the background. The test waits for
    # ATTACHING, by which time the client has sent ATTACH, before answering it.
    in_background do
      channel.subscribe do |msg|
        received_messages << msg
      end
    end
    in_background { channel.attach }
    await_state(channel, :attaching)

    # Respond to ATTACH request
    mock_ws.active_connection.send_to_client(action: :attached, channel: channel_name, flags: 0)
    await_state(channel, :attached)

    # Send a MESSAGE ProtocolMessage with extra unknown attributes.
    # The raw JSON includes fields that don't exist in the current spec.
    # The client must ignore these and process the message normally.
    mock_ws.active_connection.send_to_client_raw(
      'action' => 15, # MESSAGE
      'channel' => channel_name,
      'messages' => [
        {
          'name' => 'test-event',
          'data' => 'hello',
          'serial' => 'msg-serial-1'
        }
      ],
      'unknownField1' => 'some-future-value',
      'unknownField2' => 42,
      'unknownNestedObject' => {
        'nestedKey' => 'nestedValue'
      },
      'unknownArray' => [1, 2, 3]
    )

    # Wait for the message to be delivered to the subscriber
    await_condition('the message to be delivered') { received_messages.length >= 1 }

    # Message was delivered successfully despite unknown fields
    expect(received_messages.length).to eq(1)
    expect(received_messages[0].name).to eq('test-event')
    expect(received_messages[0].data).to eq('hello')

    # Connection remains healthy
    expect(client.connection.state).to eq(:connected)
    expect(channel.state).to eq(:attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTF1/unknown-action-handled-1
  it 'RTF1 - ProtocolMessage with unknown action enum value is handled gracefully' do
    channel_name = "test-RTF1-unknown-action-#{random_id}"
    state_changes = []

    mock_ws = connected_mock_websocket

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, use_binary_protocol: false)

    # Record connection state changes to detect unexpected disconnections
    client.connection.on do |change|
      state_changes << change.current
    end

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Send a ProtocolMessage with an unknown action value.
    # Action 254 is not defined in the current spec.
    mock_ws.active_connection.send_to_client_raw(
      'action' => 254,
      'channel' => channel_name,
      'unknownPayload' => 'future-feature-data'
    )

    # Send a normal HEARTBEAT to verify the connection is still processing messages
    mock_ws.active_connection.send_to_client(action: :heartbeat)

    # Give the client time to process both messages
    # NOTE: the specification polls a condition that is always true for up to 1s, which
    # only gives the client time. Processing pending events does that here.
    process_pending_events

    # Connection should still be CONNECTED - the unknown action was silently ignored
    expect(client.connection.state).to eq(:connected)

    # No unexpected state transitions occurred (only the initial connecting -> connected)
    expect(state_changes).to contain_in_order(:connecting, :connected)
    # Verify no disconnected or failed states appeared
    expect(state_changes).not_to include(:disconnected)
    expect(state_changes).not_to include(:failed)

    close_client(client)
  end

  # UTS: realtime/unit/RSF1/message-unrecognised-attrs-0
  it 'RSF1 - Message with unrecognised attributes is deserialized without error' do
    channel_name = "test-RSF1-extra-attrs-#{random_id}"
    received_messages = []

    mock_ws = connected_mock_websocket

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel = client.channels.get(channel_name)
    # NOTE: subscribe and attach run in the background, as in the first test.
    in_background do
      channel.subscribe do |msg|
        received_messages << msg
      end
    end
    in_background { channel.attach }
    await_state(channel, :attaching)

    # Respond to ATTACH request
    mock_ws.active_connection.send_to_client(action: :attached, channel: channel_name, flags: 0)
    await_state(channel, :attached)

    # Send a MESSAGE ProtocolMessage where the individual messages within
    # the messages array contain unknown fields. The ProtocolMessage itself
    # is well-formed, but the Message objects have extra attributes.
    mock_ws.active_connection.send_to_client_raw(
      'action' => 15, # MESSAGE
      'channel' => channel_name,
      'messages' => [
        {
          'name' => 'event-1',
          'data' => 'payload-1',
          'serial' => 'serial-1',
          'futureField' => 'future-value',
          'futureNumber' => 99,
          'futureObject' => { 'nested' => true }
        },
        {
          'name' => 'event-2',
          'data' => 'payload-2',
          'serial' => 'serial-2',
          'anotherUnknownField' => [1, 2, 3]
        }
      ]
    )

    # Wait for both messages to be delivered
    await_condition('both messages to be delivered') { received_messages.length >= 2 }

    # Both messages were delivered successfully despite unknown fields
    expect(received_messages.length).to eq(2)

    # Known fields were correctly parsed
    expect(received_messages[0].name).to eq('event-1')
    expect(received_messages[0].data).to eq('payload-1')

    expect(received_messages[1].name).to eq('event-2')
    expect(received_messages[1].data).to eq('payload-2')

    # Connection and channel remain healthy
    expect(client.connection.state).to eq(:connected)
    expect(channel.state).to eq(:attached)
    close_client(client)
  end
end
