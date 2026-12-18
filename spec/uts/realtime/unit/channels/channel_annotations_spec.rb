# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_annotations.md in ably/specification.
#
# Spec points: RTL26, RTAN1, RTAN1a, RTAN1b, RTAN1c, RTAN1d, RTAN2, RTAN2a, RTAN3, RTAN3a,
# RTAN4, RTAN4a, RTAN4b, RTAN4c, RTAN4d, RTAN4e, RTAN4e1, RTAN5, RTAN5a
#
# ably-ruby 2.x has no annotations. Channel#annotations is an
# Ably::PubSub::Realtime::Annotations with publish, delete, get, subscribe and unsubscribe,
# as the REST tests name them. An annotation to publish is written as a Hash, as in the
# REST tests. publish and delete block until the ACK or NACK; the mock answers at once.
# subscribe and unsubscribe take the type (RTAN4a's name for RTL7's name) as their
# argument and the listener as the block, as Channel#subscribe does.
#
# NOTE: the section "RTAN3a - get is identical to RestAnnotations#get" has no Test ID and
# no pseudocode: it points at the RSAN3 tests of uts/rest/unit/channel/annotations.md. There
# is nothing to translate here.

require 'logger'
require 'stringio'
require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_annotations' do
  # The specification's logHandler that appends the message of each WARN event to
  # +log_messages+: a Ruby Logger whose formatter records them.
  def warn_capturing_logger(log_messages)
    ::Logger.new(StringIO.new).tap do |logger|
      logger.formatter = lambda do |severity, _time, _progname, message|
        log_messages << message.to_s if severity == 'WARN'
        ''
      end
    end
  end

  # UTS: realtime/unit/RTL26/annotations-attribute-type-0
  it 'RTL26 - channel.annotations returns RealtimeAnnotations' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get('test-RTL26')

    expect(channel.annotations).to be_a(Ably::PubSub::Realtime::Annotations)
    close_client(client)
  end

  # UTS: realtime/unit/RTAN1a/publish-sends-annotation-0
  it 'RTAN1a, RTAN1c - publish sends ANNOTATION ProtocolMessage with ANNOTATION_CREATE' do
    channel_name = "test-RTAN1-publish-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        captured_messages << msg
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish, :annotation_publish)
          )
        elsif msg.action == :annotation
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.annotations.publish('msg-serial-1', {
      type: 'com.example.reaction',
      name: 'like'
    })

    annotation_pm = captured_messages.reverse.find { |pm| pm.action == :annotation }
    expect(annotation_pm).not_to be_nil

    expect(annotation_pm.channel).to eq(channel_name)
    expect(annotation_pm.annotations.length).to eq(1)

    ann = annotation_pm.annotations[0]
    expect(ann.action).to eq(0) # AnnotationAction.ANNOTATION_CREATE
    expect(ann.message_serial).to eq('msg-serial-1')
    expect(ann.type).to eq('com.example.reaction')
    expect(ann.name).to eq('like')
    close_client(client)
  end

  # UTS: realtime/unit/RTAN1a/validates-type-required-1
  it 'RTAN1a - publish validates type is required' do
    channel_name = "test-RTAN1a-validate-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish, :annotation_publish)
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Error code is implementation-defined; RSAN1a3 does not mandate a specific code
    expect {
      channel.annotations.publish('msg-serial-1', {
        name: 'like'
      })
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error).not_to be_nil
    }
    close_client(client)
  end

  # UTS: realtime/unit/RTAN1a/encodes-data-json-2
  it 'RTAN1a - publish encodes data per RSL4' do
    channel_name = "test-RTAN1a-encode-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        captured_messages << msg
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish, :annotation_publish)
          )
        elsif msg.action == :annotation
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.annotations.publish('msg-serial-1', {
      type: 'com.example.data',
      data: { 'key' => 'value', 'nested' => { 'a' => 1 } }
    })

    annotation_pm = captured_messages.reverse.find { |pm| pm.action == :annotation }
    expect(annotation_pm).not_to be_nil

    ann = annotation_pm.annotations[0]
    expect(ann.data).to be_a(String)
    expect(ann.encoding).to eq('json')
    expect(JSON.parse(ann.data)).to eq('key' => 'value', 'nested' => { 'a' => 1 })
    close_client(client)
  end

  # UTS: realtime/unit/RTAN1b/publish-channel-state-0
  it 'RTAN1b - publish has same connection and channel state conditions as message publishing' do
    channel_name = "test-RTAN1b-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Send ERROR to put channel in FAILED state
          mock_ws.active_connection.send_to_client(
            action: :error,
            channel: channel_name,
            error: { code: 40160, message: 'Not permitted' }
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Attempt attach — will fail, putting channel in FAILED
    begin
      channel.attach
    rescue Ably::Exceptions::BaseAblyException
      # Expected — channel is now FAILED
    end

    expect(channel.state).to eq(:failed)

    expect {
      channel.annotations.publish('msg-serial-1', {
        type: 'com.example.reaction',
        name: 'like'
      })
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error).not_to be_nil
    }
    close_client(client)
  end

  # UTS: realtime/unit/RTAN1d/publish-ack-nack-0
  it 'RTAN1d - publish indicates success/failure via ACK/NACK' do
    # ACK case
    channel_name = "test-RTAN1d-ack-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish, :annotation_publish)
          )
        elsif msg.action == :annotation
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Should resolve without error
    channel.annotations.publish('msg-serial-1', {
      type: 'com.example.reaction',
      name: 'like'
    })
    # If we get here, publish succeeded (no assertion needed beyond no throw)
    close_client(client)

    # NACK case
    nack_channel_name = "test-RTAN1d-nack-#{random_id}"

    nack_mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          nack_mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: nack_channel_name,
            flags: attach_flags(:publish, :annotation_publish)
          )
        elsif msg.action == :annotation
          nack_mock_ws.active_connection.send_to_client(
            action: :nack,
            msg_serial: msg.msg_serial,
            count: 1,
            error: { code: 40160, message: 'Not permitted' }
          )
        end
      end
    )

    nack_client = realtime_client(nack_mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    nack_channel = nack_client.channels.get(nack_channel_name)

    in_background { nack_client.connect }
    await_state(nack_client.connection, :connected)
    nack_channel.attach

    expect {
      nack_channel.annotations.publish('msg-serial-1', {
        type: 'com.example.reaction',
        name: 'like'
      })
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40160)
    }
    close_client(nack_client)
  end

  # UTS: realtime/unit/RTAN2a/delete-sends-annotation-0
  it 'RTAN2a - delete sends ANNOTATION ProtocolMessage with ANNOTATION_DELETE' do
    channel_name = "test-RTAN2-delete-#{random_id}"
    captured_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        captured_messages << msg
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish, :annotation_publish)
          )
        elsif msg.action == :annotation
          mock_ws.active_connection.send_to_client(
            action: :ack,
            msg_serial: msg.msg_serial,
            count: 1
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.annotations.delete('msg-serial-1', {
      type: 'com.example.reaction',
      name: 'like'
    })

    annotation_pm = captured_messages.reverse.find { |pm| pm.action == :annotation }
    expect(annotation_pm).not_to be_nil

    ann = annotation_pm.annotations[0]
    expect(ann.action).to eq(1) # AnnotationAction.ANNOTATION_DELETE
    expect(ann.message_serial).to eq('msg-serial-1')
    expect(ann.type).to eq('com.example.reaction')
    expect(ann.name).to eq('like')
    close_client(client)
  end

  # UTS: realtime/unit/RTAN4a/subscribe-delivers-annotations-0
  it 'RTAN4a, RTAN4b - subscribe delivers annotations from ANNOTATION ProtocolMessage' do
    channel_name = "test-RTAN4-subscribe-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish, :annotation_publish, :annotation_subscribe)
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    received_annotations = []
    channel.annotations.subscribe do |annotation|
      received_annotations << annotation
    end

    # Server sends ANNOTATION ProtocolMessage with two annotations
    mock_ws.active_connection.send_to_client(
      action: :annotation,
      channel: channel_name,
      annotations: [
        {
          'id' => 'ann-1',
          'action' => 0,
          'type' => 'com.example.reaction',
          'name' => 'like',
          'clientId' => 'user-1',
          'serial' => 'ann-serial-1',
          'messageSerial' => 'msg-serial-1',
          'timestamp' => 1700000000000
        },
        {
          'id' => 'ann-2',
          'action' => 0,
          'type' => 'com.example.reaction',
          'name' => 'heart',
          'clientId' => 'user-2',
          'serial' => 'ann-serial-2',
          'messageSerial' => 'msg-serial-1',
          'timestamp' => 1700000001000
        }
      ]
    )

    # NOTE: the specification asserts at once; the listener runs on the dispatch thread.
    process_pending_events

    expect(received_annotations.length).to eq(2)

    ann1 = received_annotations[0]
    expect(ann1).to be_a(Ably::Models::Annotation)
    expect(ann1.id).to eq('ann-1')
    expect(ann1.action).to eq(:annotation_create)
    expect(ann1.type).to eq('com.example.reaction')
    expect(ann1.name).to eq('like')
    expect(ann1.client_id).to eq('user-1')
    expect(ann1.serial).to eq('ann-serial-1')
    expect(ann1.message_serial).to eq('msg-serial-1')
    expect(as_ms(ann1.timestamp)).to eq(1700000000000)

    ann2 = received_annotations[1]
    expect(ann2.name).to eq('heart')
    expect(ann2.client_id).to eq('user-2')
    close_client(client)
  end

  # UTS: realtime/unit/RTAN4c/subscribe-type-filter-0
  it 'RTAN4c - subscribe with type filter delivers only matching annotations' do
    channel_name = "test-RTAN4c-filter-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish, :annotation_publish, :annotation_subscribe)
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    reaction_annotations = []
    channel.annotations.subscribe('com.example.reaction') do |annotation|
      reaction_annotations << annotation
    end

    # Server sends mixed annotation types
    mock_ws.active_connection.send_to_client(
      action: :annotation,
      channel: channel_name,
      annotations: [
        {
          'action' => 0,
          'type' => 'com.example.reaction',
          'name' => 'like',
          'messageSerial' => 'msg-serial-1',
          'serial' => 'ann-serial-1',
          'timestamp' => 1700000000000
        },
        {
          'action' => 0,
          'type' => 'com.example.comment',
          'name' => 'text',
          'messageSerial' => 'msg-serial-1',
          'serial' => 'ann-serial-2',
          'timestamp' => 1700000001000
        },
        {
          'action' => 0,
          'type' => 'com.example.reaction',
          'name' => 'heart',
          'messageSerial' => 'msg-serial-1',
          'serial' => 'ann-serial-3',
          'timestamp' => 1700000002000
        }
      ]
    )

    # NOTE: the specification asserts at once; the listener runs on the dispatch thread.
    process_pending_events

    # Only reaction annotations delivered
    expect(reaction_annotations.length).to eq(2)
    expect(reaction_annotations[0].name).to eq('like')
    expect(reaction_annotations[1].name).to eq('heart')
    close_client(client)
  end

  # UTS: realtime/unit/RTAN4d/subscribe-implicit-attach-0
  it 'RTAN4d - subscribe implicitly attaches channel' do
    channel_name = "test-RTAN4d-attach-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish, :annotation_publish, :annotation_subscribe)
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    # Default attachOnSubscribe is true
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(channel.state).to eq(:initialized)

    channel.annotations.subscribe { |_annotation| nil }

    # Wait for implicit attach to complete
    await_state(channel, :attached)

    expect(channel.state).to eq(:attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTAN4e/subscribe-warns-no-mode-0
  it 'RTAN4e - subscribe warns when ANNOTATION_SUBSCRIBE mode not granted' do
    channel_name = "test-RTAN4e-warn-#{random_id}"
    log_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Respond with ATTACHED but WITHOUT ANNOTATION_SUBSCRIBE flag
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish)
          )
        end
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      logger: warn_capturing_logger(log_messages)
    )
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    channel.annotations.subscribe { |_annotation| nil }

    # NOTE: the specification asserts at once. Processing pending events first lets a
    # warning logged on the client's own threads land.
    process_pending_events

    # A warning should have been logged about ANNOTATION_SUBSCRIBE mode
    expect(log_messages.length).to be >= 1
    found_warning = log_messages.any? { |msg| msg.include?('ANNOTATION_SUBSCRIBE') }
    expect(found_warning).to eq(true)
    close_client(client)
  end

  # UTS: realtime/unit/RTAN4e1/no-warn-unattached-0
  it 'RTAN4e1 - subscribe does not warn when not attached and attachOnSubscribe is false' do
    channel_name = "test-RTAN4e1-#{random_id}"
    log_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end
    )

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      logger: warn_capturing_logger(log_messages)
    )
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Channel is INITIALIZED, not attached
    expect(channel.state).to eq(:initialized)

    channel.annotations.subscribe { |_annotation| nil }

    # NOTE: the specification asserts at once. Processing pending events first lets a
    # warning logged on the client's own threads land, so the assertion can fail.
    process_pending_events

    # No warning about ANNOTATION_SUBSCRIBE should be logged
    found_warning = log_messages.any? { |msg| msg.include?('ANNOTATION_SUBSCRIBE') }
    expect(found_warning).to eq(false)
    close_client(client)
  end

  # UTS: realtime/unit/RTAN5a/unsubscribe-removes-listeners-0
  it 'RTAN5a - unsubscribe removes listeners' do
    channel_name = "test-RTAN5-unsub-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish, :annotation_publish, :annotation_subscribe)
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    received_annotations = []
    listener = lambda do |annotation|
      received_annotations << annotation
    end
    channel.annotations.subscribe(&listener)

    # Send first annotation — should be received
    mock_ws.active_connection.send_to_client(
      action: :annotation,
      channel: channel_name,
      annotations: [
        {
          'action' => 0,
          'type' => 'com.example.reaction',
          'name' => 'like',
          'messageSerial' => 'msg-serial-1',
          'serial' => 'ann-serial-1',
          'timestamp' => 1700000000000
        }
      ]
    )

    # NOTE: the specification asserts at once; the listener runs on the dispatch thread.
    process_pending_events

    expect(received_annotations.length).to eq(1)

    # Unsubscribe
    channel.annotations.unsubscribe(&listener)

    # Send second annotation — should NOT be received
    mock_ws.active_connection.send_to_client(
      action: :annotation,
      channel: channel_name,
      annotations: [
        {
          'action' => 0,
          'type' => 'com.example.reaction',
          'name' => 'heart',
          'messageSerial' => 'msg-serial-1',
          'serial' => 'ann-serial-2',
          'timestamp' => 1700000001000
        }
      ]
    )

    # NOTE: the specification asserts at once. Processing pending events first makes sure
    # the second annotation has been handled, so the assertion can fail.
    process_pending_events

    # Only the first annotation was received
    expect(received_annotations.length).to eq(1)
    expect(received_annotations[0].name).to eq('like')
    close_client(client)
  end

  # UTS: realtime/unit/RTAN5a/unsubscribe-type-filter-1
  it 'RTAN5a - unsubscribe with type removes only type-filtered listener' do
    channel_name = "test-RTAN5a-typed-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success(connected_message)
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            flags: attach_flags(:publish, :annotation_publish, :annotation_subscribe)
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    reaction_received = []
    comment_received = []

    reaction_listener = ->(ann) { reaction_received << ann }
    comment_listener = ->(ann) { comment_received << ann }

    channel.annotations.subscribe('com.example.reaction', &reaction_listener)
    channel.annotations.subscribe('com.example.comment', &comment_listener)

    # Unsubscribe only reactions
    channel.annotations.unsubscribe('com.example.reaction', &reaction_listener)

    # Send both types
    mock_ws.active_connection.send_to_client(
      action: :annotation,
      channel: channel_name,
      annotations: [
        {
          'action' => 0,
          'type' => 'com.example.reaction',
          'name' => 'like',
          'messageSerial' => 'msg-serial-1',
          'serial' => 'ann-serial-1',
          'timestamp' => 1700000000000
        },
        {
          'action' => 0,
          'type' => 'com.example.comment',
          'name' => 'text',
          'messageSerial' => 'msg-serial-1',
          'serial' => 'ann-serial-2',
          'timestamp' => 1700000001000
        }
      ]
    )

    # NOTE: the specification asserts at once; the listeners run on the dispatch thread.
    process_pending_events

    # Reactions unsubscribed, comments still active
    expect(reaction_received.length).to eq(0)
    expect(comment_received.length).to eq(1)
    expect(comment_received[0].type).to eq('com.example.comment')
    close_client(client)
  end
end
