# frozen_string_literal: true

# Derived from uts/rest/integration/mutable_messages.md in ably/specification.
#
# Spec points: RSL1n, RSL11, RSL14, RSL15, RSL15g, RSL15h, MPD3, RSAN1, RSAN2, RSAN3

require 'uts/uts_helper'
require 'base64'
require 'json'

RSpec.describe 'UTS rest/integration/mutable_messages' do
  get_message_unimplemented = 'RSL11: RestChannel#get_message is not implemented'
  get_message_versions_unimplemented = 'RSL14: RestChannel#get_message_versions is not implemented'
  patch_message_unimplemented = 'RSL15: RestChannel#patch_message and the MessagePatches types are not implemented'
  annotations_unimplemented = 'RSAN1-3: RestChannel#annotations is not implemented'

  let(:action) { Ably::Models::Message::ACTION }

  def mutable_channel(prefix, **channel_options)
    client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
    client.channels.get("mutable:#{prefix}-#{random_id}", channel_options)
  end

  # poll_until_success over channel.get_message(serial) until the stored message has
  # reached +version_serial+.
  def poll_for_version(channel, serial, version_serial)
    poll_until_success('message version') do
      msg = channel.get_message(serial)
      msg.version.serial == version_serial ? msg : nil
    end
  end

  with_protocol_variants do
    # UTS: rest/integration/RSL1n/publish-returns-serials-0
    it 'RSL1n - publish returns serials from sandbox' do
      channel = mutable_channel('test-RSL1n-serials')

      result1 = channel.publish('event1', 'data1')
      expect(result1).to be_a(Ably::Models::PublishResult)
      expect(result1.serials).to be_a(Array)
      expect(result1.serials.length).to eq(1)
      expect(result1.serials[0]).to be_a(String)
      expect(result1.serials[0].length).to be > 0

      result2 = channel.publish([
        Ably::Models::Message(name: 'event2', data: 'data2'),
        Ably::Models::Message(name: 'event3', data: 'data3'),
        Ably::Models::Message(name: 'event4', data: 'data4')
      ])
      expect(result2.serials.length).to eq(3)
      result2.serials.each do |serial|
        expect(serial).to be_a(String)
        expect(serial.length).to be > 0
      end

      expect(result2.serials[0]).not_to eq(result2.serials[1])
      expect(result2.serials[1]).not_to eq(result2.serials[2])
    end

    # UTS: rest/integration/RSL11/get-message-by-serial-0
    it 'RSL11 - getMessage retrieves published message', deviation: get_message_unimplemented do
      channel = mutable_channel('test-RSL11-getMessage')

      publish_result = channel.publish('test-event', 'hello world')
      serial = publish_result.serials[0]

      msg = poll_until_success('getMessage') { channel.get_message(serial) }

      expect(msg).to be_a(Ably::Models::Message)
      expect(msg.name).to eq('test-event')
      expect(msg.data).to eq('hello world')
      expect(msg.serial).to eq(serial)
      expect(msg.action).to eq(action.MessageCreate)
      expect(msg.timestamp).not_to be_nil
    end

    # UTS: rest/integration/RSL15/update-message-0
    it 'RSL15 - updateMessage updates a published message', deviation: get_message_unimplemented do
      channel = mutable_channel('test-RSL15-update')

      publish_result = channel.publish('original', 'original-data')
      serial = publish_result.serials[0]

      update_result = channel.update_message(
        Ably::Models::Message(serial: serial, name: 'updated', data: 'updated-data'),
        Ably::Models::MessageOperation.new(description: 'edited content')
      )

      expect(update_result).to be_a(Ably::Models::UpdateDeleteResult)
      expect(update_result.version_serial).to be_a(String)
      expect(update_result.version_serial.length).to be > 0

      updated_msg = poll_until_success('update visible') do
        msg = channel.get_message(serial)
        msg.action == action.MessageUpdate ? msg : nil
      end
      expect(updated_msg.name).to eq('updated')
      expect(updated_msg.data).to eq('updated-data')
      expect(updated_msg.action).to eq(action.MessageUpdate)
      expect(updated_msg.version.description).to eq('edited content')
    end

    # UTS: rest/integration/RSL15/delete-message-1
    it 'RSL15 - deleteMessage deletes a published message', deviation: get_message_unimplemented do
      channel = mutable_channel('test-RSL15-delete')

      publish_result = channel.publish('to-delete', 'delete-me')
      serial = publish_result.serials[0]

      delete_result = channel.delete_message(Ably::Models::Message(serial: serial))

      expect(delete_result).to be_a(Ably::Models::UpdateDeleteResult)
      expect(delete_result.version_serial).to be_a(String)
      expect(delete_result.version_serial.length).to be > 0

      deleted_msg = poll_until_success('delete visible') do
        msg = channel.get_message(serial)
        msg.action == action.MessageDelete ? msg : nil
      end
      expect(deleted_msg.action).to eq(action.MessageDelete)
    end

    # UTS: rest/integration/RSL14/get-message-versions-0
    it 'RSL14 - getMessageVersions returns version history', deviation: get_message_versions_unimplemented do
      channel = mutable_channel('test-RSL14-versions')

      publish_result = channel.publish('versioned', 'v1')
      serial = publish_result.serials[0]

      channel.update_message(Ably::Models::Message(serial: serial, data: 'v2'),
                             Ably::Models::MessageOperation.new(description: 'first edit'))
      channel.update_message(Ably::Models::Message(serial: serial, data: 'v3'),
                             Ably::Models::MessageOperation.new(description: 'second edit'))

      versions = poll_until_success('3 versions') do
        result = channel.get_message_versions(serial)
        result.items.length >= 3 ? result : nil
      end

      expect(versions).to be_a(Ably::Models::PaginatedResult)
      expect(versions.items.length).to be >= 3
      versions.items.each do |item|
        expect(item).to be_a(Ably::Models::Message)
        expect(item.serial).to eq(serial)
      end
    end

    # UTS: rest/integration/RSL15/append-message-2
    it 'RSL15 - appendMessage appends to a published message' do
      channel = mutable_channel('test-RSL15-append')

      publish_result = channel.publish('appendable', 'original')
      serial = publish_result.serials[0]

      append_result = channel.append_message(
        Ably::Models::Message(serial: serial, data: 'appended-data'),
        Ably::Models::MessageOperation.new(description: 'appended content')
      )

      expect(append_result).to be_a(Ably::Models::UpdateDeleteResult)
      expect(append_result.version_serial).to be_a(String)
      expect(append_result.version_serial.length).to be > 0
    end

    # UTS: rest/integration/RSL15/patch-message-3
    it 'RSL15 - patchMessage patches values inside JSON data and headers', deviation: patch_message_unimplemented do
      channel = mutable_channel('test-RSL15-patch')

      publish_result = channel.publish(Ably::Models::Message(
        name: 'patchable',
        data: { 'content' => [{ 'text' => 'Hel' }], 'status' => 'draft', 'tmp' => true },
        extras: { 'headers' => { 'draft' => 'true', 'author' => 'a' } }
      ))
      serial = publish_result.serials[0]

      patch_result = channel.patch_message(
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

      patched_msg = poll_for_version(channel, serial, patch_result.version_serial)

      expect(patch_result).to be_a(Ably::Models::UpdateDeleteResult)
      expect(patch_result.version_serial).to be_a(String)
      expect(patch_result.version_serial.length).to be > 0
      expect(patched_msg.serial).to eq(serial)
      expect(patched_msg.name).to eq('patchable')
      expect(patched_msg.action).to eq(action.MessageUpdate)
      expect(patched_msg.version.description).to eq('patched content')
      expect(patched_msg.data).to eq(
        'content' => [{ 'text' => 'Hello' }, { 'text' => 'world' }],
        'status' => 'done',
        'count' => 2
      )
      expect(patched_msg.extras['headers']).to eq('author' => 'a', 'status' => 'complete')
    end

    # UTS: rest/integration/RSL15g/patch-values-round-trip-0
    it 'RSL15g, MPD3 - patch values of every type are applied as sent', deviation: patch_message_unimplemented do
      channel = mutable_channel('test-RSL15g-values')

      publish_result = channel.publish('values', { 'initial' => true })
      serial = publish_result.serials[0]

      patch_result = channel.patch_message(
        Ably::Models::Message(
          serial: serial,
          patches: Ably::Models::MessagePatches.new(data: [
            Ably::Models::MessagePatchDataOperation.new(op: 'set', path: '/string', data: 'text'),
            Ably::Models::MessagePatchDataOperation.new(op: 'set', path: '/number', data: 42),
            Ably::Models::MessagePatchDataOperation.new(op: 'set', path: '/boolean', data: false),
            Ably::Models::MessagePatchDataOperation.new(op: 'set', path: '/null', data: nil),
            Ably::Models::MessagePatchDataOperation.new(op: 'set', path: '/object', data: { 'b' => 1 }),
            Ably::Models::MessagePatchDataOperation.new(op: 'set', path: '/array', data: [1, 'two'])
          ])
        )
      )

      patched_msg = poll_for_version(channel, serial, patch_result.version_serial)

      expect(patched_msg.data).to eq(
        'initial' => true,
        'string' => 'text',
        'number' => 42,
        'boolean' => false,
        'null' => nil,
        'object' => { 'b' => 1 },
        'array' => [1, 'two']
      )
    end

    # UTS: rest/integration/RSL15/patch-json-text-4
    it 'RSL15 - patchMessage patches JSON text held in string data', deviation: patch_message_unimplemented do
      channel = mutable_channel('test-RSL15-patch-text')

      text = '{ "content" : [ {"text":"Hel"} ], "tmp": 1, "n": 1.0 }'
      publish_result = channel.publish('text', text)
      serial = publish_result.serials[0]

      patch_result = channel.patch_message(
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

      patched_msg = poll_for_version(channel, serial, patch_result.version_serial)

      expect(patched_msg.data).to be_a(String)
      expect(JSON.parse(patched_msg.data)).to eq(
        'content' => [{ 'text' => 'Hello "world"' }, 'end'],
        'n' => 1,
        'obj' => { 'spaced' => 1 }
      )
      expect(patched_msg.encoding.nil? || patched_msg.encoding == '').to be true
    end

    # UTS: rest/integration/RSL15h/patch-encrypted-channel-rejected-0
    it 'RSL15h - patchMessage fails on an encrypted channel, while updateMessage works', deviation: patch_message_unimplemented do
      channel = mutable_channel('test-RSL15h-encrypted',
                                cipher: { key: Base64.decode64('WUP6u0K7MXI5Zeo0VppPwg=='), algorithm: 'aes', mode: 'cbc' })

      publish_result = channel.publish('secret', { 'text' => 'Hel' })
      serial = publish_result.serials[0]

      patch_error = nil
      expect {
        channel.patch_message(Ably::Models::Message(
          serial: serial,
          patches: Ably::Models::MessagePatches.new(data: [
            Ably::Models::MessagePatchDataOperation.new(op: 'append', path: '/text', data: 'lo')
          ])
        ))
      }.to raise_error(Ably::Exceptions::BaseAblyException) { |error| patch_error = error }

      update_result = channel.update_message(
        Ably::Models::Message(serial: serial, data: { 'text' => 'Hello' }),
        Ably::Models::MessageOperation.new(description: 'updated')
      )

      updated_msg = poll_for_version(channel, serial, update_result.version_serial)

      versions = poll_until_success('2 versions') do
        page = channel.get_message_versions(serial)
        page.items.length >= 2 ? page : nil
      end

      expect(patch_error.code).to eq(40000)
      expect(patch_error.status).to eq(400)
      expect(updated_msg.action).to eq(action.MessageUpdate)
      expect(updated_msg.data).to eq('text' => 'Hello')
      expect(updated_msg.version.description).to eq('updated')

      expect(versions.items.length).to eq(2)
      versions.items.each do |item|
        expect([serial, update_result.version_serial]).to include(item.version.serial)
      end
    end

    # UTS: rest/integration/RSAN1/annotation-lifecycle-0
    it 'RSAN1, RSAN2 - publish and delete annotations on a message', deviation: annotations_unimplemented do
      channel = mutable_channel('test-RSAN-lifecycle')

      publish_result = channel.publish('annotatable', 'content')
      serial = publish_result.serials[0]

      channel.annotations.publish(serial, Ably::Models::Annotation.new(type: 'com.ably.reactions', name: 'like'))

      annotations = poll_until_success('annotation visible') do
        result = channel.annotations.get(serial)
        result.items.length >= 1 ? result : nil
      end

      expect(annotations.items.length).to be >= 1
      found = false
      annotations.items.each do |ann|
        next unless ann.type == 'com.ably.reactions' && ann.name == 'like'

        found = true
        expect(ann.action).to eq(Ably::Models::Annotation::ACTION.AnnotationCreate)
        expect(ann.message_serial).to eq(serial)
      end
      expect(found).to be true

      channel.annotations.delete(serial, Ably::Models::Annotation.new(type: 'com.ably.reactions', name: 'like'))
    end

    # UTS: rest/integration/RSAN3/get-annotations-paginated-0
    it 'RSAN3 - get annotations returns PaginatedResult', deviation: annotations_unimplemented do
      channel = mutable_channel('test-RSAN3-paginated')

      publish_result = channel.publish('multi-annotated', 'content')
      serial = publish_result.serials[0]

      channel.annotations.publish(serial, Ably::Models::Annotation.new(type: 'com.ably.reactions', name: 'like'))
      channel.annotations.publish(serial, Ably::Models::Annotation.new(type: 'com.ably.reactions', name: 'heart'))

      result = poll_until_success('2 annotations') do
        r = channel.annotations.get(serial)
        r.items.length >= 2 ? r : nil
      end

      expect(result).to be_a(Ably::Models::PaginatedResult)
      expect(result.items.length).to be >= 2
      result.items.each do |ann|
        expect(ann).to be_a(Ably::Models::Annotation)
        expect(ann.message_serial).to eq(serial)
        expect(ann.type).to eq('com.ably.reactions')
        expect(ann.timestamp).not_to be_nil
      end
    end
  end
end
