# frozen_string_literal: true

# Derived from uts/realtime/integration/mutable_messages_test.md in ably/specification.
#
# Spec points: RTL28, RTL31, RTL32, RTL32f, TM2v, TM9, MPD4, RTAN1, RTAN2, RTAN4

require 'uts/uts_helper'
require 'json'

# All channel names use the mutable: namespace, which the test app setup configures with
# mutableMessages: true.
RSpec.describe 'UTS realtime/integration/mutable_messages' do
  # The sandbox applies a patch itself and delivers it to subscribers as a MESSAGE_UPDATE
  # carrying the patched message, so no MESSAGE_PATCH arrives for applyPatch (TM9). The
  # tests that apply one stop here until it does (see spec/uts/deviations.md).
  def skip_unless_patch_delivered(message)
    return if message.action == :message_patch

    skip "sandbox: the patch arrived as #{message.action.to_sym}, not message_patch"
  end

  let(:api_key) { sandbox.key_str }
  let(:action) { Ably::Models::Message::ACTION }
  let(:annotation_action) { Ably::Models::Annotation::ACTION }

  # The Setup most tests here share: client A publishes and mutates, client B is attached
  # and subscribed before client A attaches. Returns client B's received messages along
  # with both clients and channels.
  def two_client_setup(channel_name)
    client_a = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)
    client_b = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)

    in_background { client_a.connect }
    in_background { client_b.connect }

    await_state(client_a.connection, :connected, timeout: 10)
    await_state(client_b.connection, :connected, timeout: 10)

    channel_a = client_a.channels.get(channel_name)
    channel_b = client_b.channels.get(channel_name)

    channel_b.attach

    # Collect all messages on client B
    received_messages = []
    channel_b.subscribe do |msg|
      received_messages << msg
    end

    channel_a.attach

    [client_a, client_b, channel_a, channel_b, received_messages]
  end

  # The Setup of the annotation tests: both channels get their modes before attaching.
  def annotation_clients
    client_a = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)
    client_b = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)

    in_background { client_a.connect }
    in_background { client_b.connect }

    await_state(client_a.connection, :connected, timeout: 10)
    await_state(client_b.connection, :connected, timeout: 10)

    [client_a, client_b]
  end

  with_protocol_variants do
    # UTS: realtime/integration/RTL32/update-message-observed-0
    it 'RTL32 - Update a message via realtime and observe on subscriber' do
      channel_name = "mutable:rt-update-#{random_id}"
      client_a, client_b, channel_a, _channel_b, received_messages = two_client_setup(channel_name)

      # Publish original message via realtime
      channel_a.publish('original', 'v1')

      # Wait for client B to receive the original
      poll_until('the original message', interval: 0.2, timeout: 10) { received_messages.length >= 1 }

      # Get the serial from the received message
      serial = received_messages[0].serial

      # Update via realtime
      update_result = channel_a.update_message(
        Ably::Models::Message(serial: serial, name: 'updated', data: 'v2'),
        Ably::Models::MessageOperation.new(description: 'edited')
      )

      # Wait for client B to receive the update event
      poll_until('the update event', interval: 0.2, timeout: 10) { received_messages.length >= 2 }

      # Update returned a result
      expect(update_result).to be_a(Ably::Models::UpdateDeleteResult)
      expect(update_result.version_serial).to be_a(String)
      expect(update_result.version_serial.length).to be > 0

      # Client B received the original
      expect(received_messages[0].action).to eq(action.MessageCreate)
      expect(received_messages[0].name).to eq('original')
      expect(received_messages[0].data).to eq('v1')
      expect(received_messages[0].serial).to be_a(String)
      expect(received_messages[0].serial.length).to be > 0

      # Client B received the update in real-time
      update_msg = received_messages[1]
      expect(update_msg.action).to eq(action.MessageUpdate)
      expect(update_msg.name).to eq('updated')
      expect(update_msg.data).to eq('v2')
      expect(update_msg.serial).to eq(serial)

      client_a.close
      client_b.close
    end

    # UTS: realtime/integration/RTL32/delete-message-observed-1
    it 'RTL32 - Delete a message via realtime and observe on subscriber' do
      channel_name = "mutable:rt-delete-#{random_id}"
      client_a, client_b, channel_a, _channel_b, received_messages = two_client_setup(channel_name)

      # Publish original
      channel_a.publish('to-delete', 'ephemeral')

      poll_until('the original message', interval: 0.2, timeout: 10) { received_messages.length >= 1 }

      serial = received_messages[0].serial

      # Delete via realtime
      delete_result = channel_a.delete_message(Ably::Models::Message(serial: serial))

      # Wait for delete event
      poll_until('the delete event', interval: 0.2, timeout: 10) { received_messages.length >= 2 }

      expect(delete_result).to be_a(Ably::Models::UpdateDeleteResult)
      expect(delete_result.version_serial).to be_a(String)
      expect(delete_result.version_serial.length).to be > 0

      # Client B received the delete event
      delete_msg = received_messages[1]
      expect(delete_msg.action).to eq(action.MessageDelete)
      expect(delete_msg.serial).to eq(serial)

      client_a.close
      client_b.close
    end

    # UTS: realtime/integration/RTL32/append-message-observed-2
    it 'RTL32 - Append to a message via realtime and observe on subscriber' do
      channel_name = "mutable:rt-append-#{random_id}"
      client_a, client_b, channel_a, _channel_b, received_messages = two_client_setup(channel_name)

      # Publish original
      channel_a.publish('appendable', 'original')

      poll_until('the original message', interval: 0.2, timeout: 10) { received_messages.length >= 1 }

      serial = received_messages[0].serial

      # Append via realtime
      append_result = channel_a.append_message(
        Ably::Models::Message(serial: serial, data: 'appended-data'),
        Ably::Models::MessageOperation.new(description: 'thread reply')
      )

      # Wait for append event
      poll_until('the append event', interval: 0.2, timeout: 10) { received_messages.length >= 2 }

      expect(append_result).to be_a(Ably::Models::UpdateDeleteResult)
      expect(append_result.version_serial).to be_a(String)
      expect(append_result.version_serial.length).to be > 0

      # Client B received the append event
      append_msg = received_messages[1]
      expect(append_msg.action).to eq(action.MessageAppend)
      expect(append_msg.data).to eq('appended-data')
      expect(append_msg.serial).to eq(serial)

      client_a.close
      client_b.close
    end

    # UTS: realtime/integration/RTL32/full-mutation-lifecycle-3
    it 'RTL32 - Full mutation lifecycle: update, append, delete observed in sequence' do
      channel_name = "mutable:rt-lifecycle-#{random_id}"
      client_a, client_b, channel_a, _channel_b, received_messages = two_client_setup(channel_name)

      # 1. Publish original
      channel_a.publish('lifecycle', 'v1')

      poll_until('the original message', interval: 0.2, timeout: 10) { received_messages.length >= 1 }

      serial = received_messages[0].serial

      # 2. Update
      channel_a.update_message(
        Ably::Models::Message(serial: serial, name: 'lifecycle', data: 'v2'),
        Ably::Models::MessageOperation.new(description: 'edit 1')
      )

      poll_until('the update event', interval: 0.2, timeout: 10) { received_messages.length >= 2 }

      # 3. Append
      channel_a.append_message(
        Ably::Models::Message(serial: serial, data: 'reply-data'),
        Ably::Models::MessageOperation.new(description: 'thread reply')
      )

      poll_until('the append event', interval: 0.2, timeout: 10) { received_messages.length >= 3 }

      # 4. Delete
      channel_a.delete_message(Ably::Models::Message(serial: serial))

      poll_until('the delete event', interval: 0.2, timeout: 10) { received_messages.length >= 4 }

      expect(received_messages.length).to eq(4)

      # Create
      expect(received_messages[0].action).to eq(action.MessageCreate)
      expect(received_messages[0].name).to eq('lifecycle')
      expect(received_messages[0].data).to eq('v1')
      expect(received_messages[0].serial).to eq(serial)

      # Update
      expect(received_messages[1].action).to eq(action.MessageUpdate)
      expect(received_messages[1].name).to eq('lifecycle')
      expect(received_messages[1].data).to eq('v2')
      expect(received_messages[1].serial).to eq(serial)

      # Append
      expect(received_messages[2].action).to eq(action.MessageAppend)
      expect(received_messages[2].data).to eq('reply-data')
      expect(received_messages[2].serial).to eq(serial)

      # Delete
      expect(received_messages[3].action).to eq(action.MessageDelete)
      expect(received_messages[3].serial).to eq(serial)

      client_a.close
      client_b.close
    end

    # UTS: realtime/integration/RTL32/patch-message-observed-4
    it 'RTL32, MPD4, TM9 - Patch a message via realtime, observe and apply on subscriber' do
      channel_name = "mutable:rt-patch-#{random_id}"
      client_a, client_b, channel_a, channel_b, received_messages = two_client_setup(channel_name)

      # Publish a message with JSON object data and headers
      channel_a.publish(Ably::Models::Message(
        name: 'patchable',
        data: { 'content' => [{ 'text' => 'Hel' }], 'status' => 'draft', 'tmp' => true },
        extras: { 'headers' => { 'draft' => 'true', 'author' => 'a' } }
      ))

      poll_until('the original message', interval: 0.2, timeout: 10) { received_messages.length >= 1 }

      original = received_messages[0]
      serial = original.serial

      # Patch via realtime
      patch_result = channel_a.patch_message(
        Ably::Models::Message(
          serial: serial,
          patches: Ably::Models::MessagePatches.new(
            data: [
              Ably::Models::MessagePatchDataOperation.new(op: 'append', path: '/content/0/text', data: 'lo'),
              Ably::Models::MessagePatchDataOperation.new(op: 'set', path: '/status', data: 'done'),
              Ably::Models::MessagePatchDataOperation.new(op: 'set', path: '/count', data: 2),
              Ably::Models::MessagePatchDataOperation.new(op: 'set', path: '/content/-', data: { 'text' => 'world' }),
              Ably::Models::MessagePatchDataOperation.new(op: 'remove', path: '/tmp')
            ],
            extras: {
              'headers' => [
                Ably::Models::MessagePatchHeaderOperation.new(op: 'set', key: 'status', value: 'complete'),
                Ably::Models::MessagePatchHeaderOperation.new(op: 'remove', key: 'draft')
              ]
            }
          )
        ),
        Ably::Models::MessageOperation.new(description: 'patched content')
      )

      # Wait for client B to receive the patch
      poll_until('the patch event', interval: 0.2, timeout: 10) { received_messages.length >= 2 }

      patch_msg = received_messages[1]
      skip_unless_patch_delivered(patch_msg)

      # Apply the patch to client B's copy of the message
      patched = Ably::Models::Message.apply_patch(original, patch_msg)

      # Read the message that Ably stores
      stored = poll_until_success('the patched version') do
        msg = channel_b.get_message(serial)
        msg.version.serial == patch_result.version_serial ? msg : nil
      end

      expect(patch_result).to be_a(Ably::Models::UpdateDeleteResult)
      expect(patch_result.version_serial).to be_a(String)
      expect(patch_result.version_serial.length).to be > 0

      # Client B received the patch, with its operations decoded per MPD4
      expect(patch_msg.action).to eq(action.MessagePatch)
      expect(patch_msg.serial).to eq(serial)
      expect(patch_msg.version.serial).to eq(patch_result.version_serial)
      expect(patch_msg.patches).to be_a(Ably::Models::MessagePatches)

      ops = patch_msg.patches.data
      expect(ops.length).to eq(5)
      expect(ops[0].op).to eq('append')
      expect(ops[0].path).to eq('/content/0/text')
      expect(ops[0].data).to eq('lo')
      expect(ops[0].encoding.nil? || ops[0].encoding == '').to be(true)
      expect(ops[1].op).to eq('set')
      expect(ops[1].path).to eq('/status')
      expect(ops[1].data).to eq('done')
      expect(ops[1].encoding.nil? || ops[1].encoding == '').to be(true)
      # MPD4a: JSON values stay as JSON text, with encoding "json"
      expect(ops[2].op).to eq('set')
      expect(ops[2].path).to eq('/count')
      expect(ops[2].data).to be_a(String)
      expect(JSON.parse(ops[2].data)).to eq(2)
      expect(ops[2].encoding).to eq('json')
      expect(ops[3].op).to eq('set')
      expect(ops[3].path).to eq('/content/-')
      expect(ops[3].data).to be_a(String)
      expect(JSON.parse(ops[3].data)).to eq('text' => 'world')
      expect(ops[3].encoding).to eq('json')
      expect(ops[4].op).to eq('remove')
      expect(ops[4].path).to eq('/tmp')
      expect(ops[4].data).to be_nil

      headers = patch_msg.patches.extras.headers
      expect(headers.length).to eq(2)
      expect(headers[0].op).to eq('set')
      expect(headers[0].key).to eq('status')
      expect(headers[0].value).to eq('complete')
      expect(headers[1].op).to eq('remove')
      expect(headers[1].key).to eq('draft')

      # Applying the patch gives the message that Ably stores
      expect(patched.serial).to eq(serial)
      expect(patched.action).to eq(action.MessageUpdate)
      expect(stored.action).to eq(action.MessageUpdate)
      expect(patched.version.serial).to eq(stored.version.serial)
      expect(patched.data).to eq(
        'content' => [{ 'text' => 'Hello' }, { 'text' => 'world' }],
        'status' => 'done',
        'count' => 2
      )
      expect(stored.data).to eq(patched.data)
      expect(patched.extras['headers']).to eq('author' => 'a', 'status' => 'complete')
      expect(stored.extras['headers']).to eq(patched.extras['headers'])

      client_a.close
      client_b.close
    end

    # UTS: realtime/integration/RTL32/patch-json-text-apply-5
    it 'RTL32, TM9f5 - Patch applied to JSON text matches the stored value' do
      channel_name = "mutable:rt-patch-text-#{random_id}"
      client_a, client_b, channel_a, channel_b, received_messages = two_client_setup(channel_name)

      # A string, not an object: it is sent, stored and delivered as text
      text = '{ "content" : [ {"text":"Hel"} ], "tmp": 1, "n": 1.0 }'
      channel_a.publish('text', text)

      poll_until('the original message', interval: 0.2, timeout: 10) { received_messages.length >= 1 }

      original = received_messages[0]
      serial = original.serial

      patch_result = channel_a.patch_message(
        Ably::Models::Message(
          serial: serial,
          patches: Ably::Models::MessagePatches.new(data: [
            Ably::Models::MessagePatchDataOperation.new(op: 'append', path: '/content/0/text', data: 'lo "world"'),
            Ably::Models::MessagePatchDataOperation.new(op: 'set', path: '/content/-', data: 'end'),
            Ably::Models::MessagePatchDataOperation.new(op: 'remove', path: '/tmp'),
            Ably::Models::MessagePatchDataOperation.new(op: 'set', path: '/obj', data: { 'spaced' => 1 })
          ])
        )
      )

      poll_until('the patch event', interval: 0.2, timeout: 10) { received_messages.length >= 2 }
      skip_unless_patch_delivered(received_messages[1])

      patched = Ably::Models::Message.apply_patch(original, received_messages[1])

      stored = poll_until_success('the patched version') do
        msg = channel_b.get_message(serial)
        msg.version.serial == patch_result.version_serial ? msg : nil
      end

      expect(original.data).to eq(text)

      # NOTE: json_parse is the SDK's JSON parser; JSON.parse here. The values are compared,
      # not the text, since TM9f5 doesn't specify the form of the resulting text.
      expect(patched.data).to be_a(String)
      expect(JSON.parse(patched.data)).to eq(
        'content' => [{ 'text' => 'Hello "world"' }, 'end'],
        'n' => 1,
        'obj' => { 'spaced' => 1 }
      )
      expect(patched.encoding.nil? || patched.encoding == '').to be(true)

      expect(stored.data).to be_a(String)
      expect(JSON.parse(stored.data)).to eq(JSON.parse(patched.data))

      client_a.close
      client_b.close
    end

    # UTS: realtime/integration/RTL28/get-message-and-versions-0
    it 'RTL28, RTL31 - getMessage and getMessageVersions from realtime channel' do
      channel_name = "mutable:rt-get-versions-#{random_id}"

      client = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)

      in_background { client.connect }
      await_state(client.connection, :connected, timeout: 10)

      channel = client.channels.get(channel_name)
      channel.attach

      # Use subscribe to capture the serial from the published message
      received_messages = []
      channel.subscribe do |msg|
        received_messages << msg
      end

      # Publish original
      channel.publish('versioned', 'v1')

      poll_until('the original message', interval: 0.2, timeout: 10) { received_messages.length >= 1 }

      serial = received_messages[0].serial

      # Update twice
      channel.update_message(
        Ably::Models::Message(serial: serial, data: 'v2'),
        Ably::Models::MessageOperation.new(description: 'first edit')
      )
      channel.update_message(
        Ably::Models::Message(serial: serial, data: 'v3'),
        Ably::Models::MessageOperation.new(description: 'second edit')
      )

      # The message store is eventually consistent: poll until the second update is visible
      # (a found message may still be a stale version). Any read error means "keep polling".
      msg = poll_until_success('the second update') do
        m = channel.get_message(serial)
        m.action == action.MessageUpdate && m.data == 'v3' ? m : nil
      end

      # getMessageVersions: poll until the full version history is visible
      versions = poll_until_success('3 versions') do
        result = channel.get_message_versions(serial)
        result.items.length >= 3 ? result : nil
      end

      # getMessage returns the latest state
      expect(msg).to be_a(Ably::Models::Message)
      expect(msg.serial).to eq(serial)
      expect(msg.data).to eq('v3')
      expect(msg.action).to eq(action.MessageUpdate)

      # getMessageVersions returns history
      expect(versions).to be_a(Ably::Models::PaginatedResult)
      expect(versions.items.length).to be >= 3 # original + 2 updates

      versions.items.each do |item|
        expect(item).to be_a(Ably::Models::Message)
        expect(item.serial).to eq(serial)
      end

      client.close
    end

    # UTS: realtime/integration/RTAN1/annotation-publish-delete-0
    it 'RTAN1, RTAN2, RTAN4 - Annotation publish, subscribe, and delete via realtime' do
      channel_name = "mutable:rt-annotations-#{random_id}"
      client_a, client_b = annotation_clients

      channel_a = client_a.channels.get(channel_name,
                                        modes: %i[publish subscribe annotation_publish annotation_subscribe])
      channel_b = client_b.channels.get(channel_name, modes: %i[subscribe annotation_subscribe])

      channel_b.attach

      # Subscribe to annotations on client B
      received_annotations = []
      channel_b.annotations.subscribe do |ann|
        received_annotations << ann
      end

      # Also subscribe to messages to capture the serial.
      # NOTE: the specification doesn't await this subscribe. It attaches channel_a
      # implicitly and returns once attached; the attach that follows then returns at once.
      received_messages = []
      channel_a.subscribe do |msg|
        received_messages << msg
      end

      channel_a.attach

      # Publish a message to annotate
      channel_a.publish('annotatable', 'content')

      poll_until('the message', interval: 0.2, timeout: 10) { received_messages.length >= 1 }

      serial = received_messages[0].serial

      # Publish an annotation via realtime
      channel_a.annotations.publish(serial, Ably::Models::Annotation.new(type: 'com.ably.reactions', name: 'like'))

      # Wait for annotation to arrive on client B
      poll_until('the annotation', interval: 0.2, timeout: 10) { received_annotations.length >= 1 }

      # Delete the annotation via realtime
      channel_a.annotations.delete(serial, Ably::Models::Annotation.new(type: 'com.ably.reactions', name: 'like'))

      # Wait for delete event on client B
      poll_until('the annotation delete', interval: 0.2, timeout: 10) { received_annotations.length >= 2 }

      expect(received_annotations.length).to eq(2)

      # Create event
      create_ann = received_annotations[0]
      expect(create_ann.action).to eq(annotation_action.AnnotationCreate)
      expect(create_ann.type).to eq('com.ably.reactions')
      expect(create_ann.name).to eq('like')
      expect(create_ann.message_serial).to eq(serial)

      # Delete event
      delete_ann = received_annotations[1]
      expect(delete_ann.action).to eq(annotation_action.AnnotationDelete)
      expect(delete_ann.type).to eq('com.ably.reactions')
      expect(delete_ann.name).to eq('like')
      expect(delete_ann.message_serial).to eq(serial)

      client_a.close
      client_b.close
    end

    # UTS: realtime/integration/RTAN4c/annotation-type-filtering-0
    it 'RTAN4c - Annotation subscribe with type filtering' do
      channel_name = "mutable:rt-ann-filter-#{random_id}"
      client_a, client_b = annotation_clients

      channel_a = client_a.channels.get(channel_name,
                                        modes: %i[publish subscribe annotation_publish annotation_subscribe])
      channel_b = client_b.channels.get(channel_name, modes: %i[subscribe annotation_subscribe])

      channel_b.attach

      # Subscribe only to "com.ably.reactions" type
      filtered_annotations = []
      channel_b.annotations.subscribe('com.ably.reactions') do |ann|
        filtered_annotations << ann
      end

      # Also subscribe to all annotations to know when all have been delivered
      all_annotations = []
      channel_b.annotations.subscribe do |ann|
        all_annotations << ann
      end

      # NOTE: not awaited in the specification; see RTAN1/annotation-publish-delete-0.
      received_messages = []
      channel_a.subscribe do |msg|
        received_messages << msg
      end

      channel_a.attach

      # Publish a message
      channel_a.publish('multi-type', 'content')

      poll_until('the message', interval: 0.2, timeout: 10) { received_messages.length >= 1 }

      serial = received_messages[0].serial

      # Publish annotations of different types
      channel_a.annotations.publish(serial, Ably::Models::Annotation.new(type: 'com.ably.reactions', name: 'like'))
      channel_a.annotations.publish(serial, Ably::Models::Annotation.new(type: 'com.example.comments', name: 'comment'))
      channel_a.annotations.publish(serial, Ably::Models::Annotation.new(type: 'com.ably.reactions', name: 'heart'))

      # Wait for all 3 annotations to arrive on client B (unfiltered listener)
      poll_until('3 annotations', interval: 0.2, timeout: 10) { all_annotations.length >= 3 }

      # Unfiltered listener got all 3
      expect(all_annotations.length).to eq(3)

      # Filtered listener got only the 2 "com.ably.reactions" annotations
      expect(filtered_annotations.length).to eq(2)
      expect(filtered_annotations[0].type).to eq('com.ably.reactions')
      expect(filtered_annotations[0].name).to eq('like')
      expect(filtered_annotations[1].type).to eq('com.ably.reactions')
      expect(filtered_annotations[1].name).to eq('heart')

      client_a.close
      client_b.close
    end

    # UTS: realtime/integration/RTAN4d/annotation-implicit-attach-0
    it 'RTAN4d - Annotation subscribe implicitly attaches channel' do
      channel_name = "mutable:rt-ann-implicit-attach-#{random_id}"

      client = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)

      in_background { client.connect }
      await_state(client.connection, :connected, timeout: 10)

      channel = client.channels.get(channel_name, modes: %i[annotation_subscribe])

      # Channel should be initialized (not attached)
      expect(channel.state).to eq(:initialized)

      # Subscribe to annotations: should trigger implicit attach.
      # NOTE: not awaited in the specification, which then awaits the ATTACHED state; the
      # blocking subscribe runs in the background.
      in_background do
        channel.annotations.subscribe do |_ann|
          # no-op
        end
      end

      # Wait for channel to become attached
      await_state(channel, :attached, timeout: 10)

      expect(channel.state).to eq(:attached)

      client.close
    end
  end
end
