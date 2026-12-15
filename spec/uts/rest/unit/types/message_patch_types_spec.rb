# frozen_string_literal: true

# Derived from uts/rest/unit/types/message_patch_types.md in ably/specification.
#
# Spec points: TM5, TM2v, MPA1, MPA2, MPA2a, MPA2b, MPA2b1, MPA2b2, MPA2b3, MPD2,
# MPD2a-MPD2d, MPD4, MPD4a, MPD4c, MPD4d, MPH2, MPH2a-MPH2c, MPU2, MPU2a, MPU2b, MPP2, MPP2a
#
# ably-ruby implements neither MESSAGE_PATCH nor message patches. The tests are written
# against the API the specification describes, under the names ably-ruby would give it:
# Message::ACTION.MessagePatch, Message#patches, and the types Ably::Models::MessagePatches,
# MessagePatchDataOperation, MessagePatchHeaderOperation, MessagePatchUserClaimOperation
# and MessagePatchPrivilegedOperation. fromEncoded is Message.from_encoded and toJson is
# #as_json.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/types/message_patch_types' do
  let(:message_action) { Ably::Models::Message::ACTION }

  # UTS: rest/unit/TM5/message-patch-action-value-0
  it 'TM5 - MessageAction includes MESSAGE_PATCH',
     deviation: 'MESSAGE_PATCH and message patches are not implemented' do
    expect(message_action.MessagePatch.to_i).to eq(6)
    expect(message_action[6]).to eq(message_action.MessagePatch)

    msg = Ably::Models::Message.from_json('serial' => 's1', 'action' => 6)
    expect(msg.action).to eq(message_action.MessagePatch)
  end

  # UTS: rest/unit/TM2v/patches-parsed-from-wire-0
  it 'TM2v, MPA2, MPD2, MPH2, MPU2, MPP2 - received patches are parsed into typed operations',
     deviation: 'MESSAGE_PATCH and message patches are not implemented' do
    msg = Ably::Models::Message.from_encoded(
      'action' => 6,
      'serial' => 'msg-serial-1',
      'version' => { 'serial' => 'version-serial-2', 'timestamp' => 1700000002000 },
      'patches' => {
        'data' => [
          { 'op' => 'append', 'path' => '/content/0/text', 'data' => ' more' },
          { 'op' => 'set', 'data' => 'replaced' },
          { 'op' => 'remove', 'path' => '/old' }
        ],
        'extras' => {
          'headers' => [
            { 'op' => 'set', 'key' => 'status', 'value' => 'complete' },
            { 'op' => 'set', 'key' => 'count', 'value' => 3 },
            { 'op' => 'set', 'key' => 'final', 'value' => true },
            { 'op' => 'remove', 'key' => 'draft' }
          ],
          'userClaim' => { 'op' => 'set', 'value' => 'moderator' },
          'privileged' => { 'op' => 'remove' }
        }
      }
    )

    expect(msg.patches).to be_a(Ably::Models::MessagePatches)

    data_ops = msg.patches.data
    expect(data_ops.length).to eq(3)
    expect(data_ops[0]).to be_a(Ably::Models::MessagePatchDataOperation)
    expect(data_ops[0].op).to eq('append')
    expect(data_ops[0].path).to eq('/content/0/text')
    expect(data_ops[0].data).to eq(' more')
    expect(data_ops[1].op).to eq('set')
    expect(data_ops[1].path.nil? || data_ops[1].path == '').to be(true)
    expect(data_ops[1].data).to eq('replaced')
    expect(data_ops[2].op).to eq('remove')
    expect(data_ops[2].path).to eq('/old')
    expect(data_ops[2].data).to be_nil

    headers = msg.patches.extras.headers
    expect(headers.length).to eq(4)
    expect(headers[0]).to be_a(Ably::Models::MessagePatchHeaderOperation)
    expect(headers[0].op).to eq('set')
    expect(headers[0].key).to eq('status')
    expect(headers[0].value).to eq('complete')
    expect(headers[1].value).to eq(3)
    expect(headers[2].value).to eq(true)
    expect(headers[3].op).to eq('remove')
    expect(headers[3].key).to eq('draft')
    expect(headers[3].value).to be_nil

    expect(msg.patches.extras.user_claim).to be_a(Ably::Models::MessagePatchUserClaimOperation)
    expect(msg.patches.extras.user_claim.op).to eq('set')
    expect(msg.patches.extras.user_claim.value).to eq('moderator')

    expect(msg.patches.extras.privileged).to be_a(Ably::Models::MessagePatchPrivilegedOperation)
    expect(msg.patches.extras.privileged.op).to eq('remove')
  end

  # UTS: rest/unit/MPD4/patch-values-decoded-0
  it 'MPD4, MPD4a, MPD4c, MPD4d - operation values are left as received, keeping JSON values as text',
     deviation: 'MESSAGE_PATCH and message patches are not implemented' do
    msg = Ably::Models::Message.from_encoded(
      'action' => 6,
      'serial' => 's1',
      'patches' => {
        'data' => [
          { 'op' => 'set', 'path' => '/a', 'data' => '{"b":1}', 'encoding' => 'json' },
          { 'op' => 'set', 'path' => '/n', 'data' => '42', 'encoding' => 'json' },
          { 'op' => 'append', 'path' => '/d', 'data' => 'text' },
          { 'op' => 'append', 'data' => 'AQI=', 'encoding' => 'base64' },
          { 'op' => 'set', 'path' => '/c', 'data' => 'x', 'encoding' => 'utf-8' },
          { 'op' => 'set', 'data' => 'AQI=', 'encoding' => 'cipher+aes-128-cbc/base64' }
        ]
      }
    )

    ops = msg.patches.data

    # MPD4a — JSON values stay as JSON text, whatever their type
    expect(ops[0].data).to eq('{"b":1}')
    expect(ops[0].encoding).to eq('json')
    expect(ops[1].data).to eq('42')
    expect(ops[1].encoding).to eq('json')

    # MPD4 — a string without an encoding is left as it is
    expect(ops[2].data).to eq('text')
    expect(ops[2].encoding.nil? || ops[2].encoding == '').to be(true)

    # MPD4d — binary is decoded from Base64
    expect(ops[3].data.encoding).to eq(Encoding::BINARY)
    expect(ops[3].data).to eq(Base64.decode64('AQI='))
    expect(ops[3].encoding.nil? || ops[3].encoding == '').to be(true)

    # MPD4c — an unexpected encoding is not inverted
    expect(ops[4].data).to eq('x')
    expect(ops[4].encoding).to eq('utf-8')

    # MPD4d, MPD4c — only base64 is decoded, and the rest of the encoding is kept
    expect(ops[5].data).to eq(Base64.decode64('AQI='))
    expect(ops[5].encoding).to eq('cipher+aes-128-cbc')
  end

  # UTS: rest/unit/MPA2/patches-serialized-to-wire-0
  it 'MPA2, MPD2, MPH2 - patches round-trip through toJson',
     deviation: 'MESSAGE_PATCH and message patches are not implemented' do
    msg = Ably::Models::Message.new(
      serial: 's1',
      action: message_action.MessagePatch,
      patches: Ably::Models::MessagePatches.new(
        data: [
          Ably::Models::MessagePatchDataOperation.new(op: 'append', path: '/text', data: 'lo'),
          Ably::Models::MessagePatchDataOperation.new(op: 'remove', path: '/old')
        ],
        extras: {
          'headers' => [Ably::Models::MessagePatchHeaderOperation.new(op: 'set', key: 'status', value: 'complete')]
        }
      )
    )
    json_data = msg.as_json

    expect(json_data['action']).to eq(6)
    expect(json_data['serial']).to eq('s1')
    expect(json_data['patches']['data']).to eq([
      { 'op' => 'append', 'path' => '/text', 'data' => 'lo' },
      { 'op' => 'remove', 'path' => '/old' }
    ])
    expect(json_data['patches']['extras']['headers']).to eq([
      { 'op' => 'set', 'key' => 'status', 'value' => 'complete' }
    ])
  end
end
