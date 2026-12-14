# frozen_string_literal: true

# Derived from uts/rest/unit/types/presence_message_types.md in ably/specification.
#
# Spec points: TP1, TP2, TP3, TP3a, TP3b, TP3c, TP3d, TP3e, TP3f, TP3g, TP3h, TP3i, TP4,
# TP5
#
# PresenceMessage is Ably::Models::PresenceMessage, built from a Hash with the wire
# (camelCase) attribute names, and PresenceAction is Ably::Models::PresenceMessage::ACTION.
# The specification's fromJson deserializes from the wire and decodes the data, which is
# what PresenceMessage.from_encoded does (TP4); PresenceMessage.from_json only builds the
# model, so the fromJson tests use from_encoded. toJson is #as_json, the wire-ready Hash.
# TP3g timestamp reads back as a Ruby Time; the tests compare it in milliseconds.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/types/presence_message_types' do
  let(:presence_action) { Ably::Models::PresenceMessage::ACTION }

  # UTS: rest/unit/TP2/presence-action-enum-values-0
  it 'TP2 - PresenceAction enum values' do
    expect(presence_action.Absent.to_i).to eq(0)
    expect(presence_action.Present.to_i).to eq(1)
    expect(presence_action.Enter.to_i).to eq(2)
    expect(presence_action.Leave.to_i).to eq(3)
    expect(presence_action.Update.to_i).to eq(4)
  end

  # UTS: rest/unit/TP3a/presence-message-attributes-0
  it 'TP3a-TP3i - PresenceMessage attributes',
     deviation: 'PresenceMessage has no extras attribute (TP3i)' do
    # TP3a - id attribute
    msg = Ably::Models::PresenceMessage.new(id: 'presence-123')
    expect(msg.id).to eq('presence-123')

    # TP3b - action attribute
    msg = Ably::Models::PresenceMessage.new(action: presence_action.Enter)
    expect(msg.action).to eq(presence_action.Enter)

    # TP3c - clientId attribute
    msg = Ably::Models::PresenceMessage.new(clientId: 'user-1')
    expect(msg.client_id).to eq('user-1')

    # TP3d - connectionId attribute
    msg = Ably::Models::PresenceMessage.new(connectionId: 'conn-1')
    expect(msg.connection_id).to eq('conn-1')

    # TP3e - data attribute (string)
    msg = Ably::Models::PresenceMessage.new(data: 'hello')
    expect(msg.data).to eq('hello')

    # TP3e - data attribute (object)
    msg = Ably::Models::PresenceMessage.new(data: { 'status' => 'online' })
    expect(msg.data).to eq({ 'status' => 'online' })

    # TP3f - encoding attribute
    msg = Ably::Models::PresenceMessage.new(encoding: 'json')
    expect(msg.encoding).to eq('json')

    # TP3g - timestamp attribute
    msg = Ably::Models::PresenceMessage.new(timestamp: 1234567890000)
    expect(as_ms(msg.timestamp)).to eq(1234567890000)

    # TP3i - extras attribute
    msg = Ably::Models::PresenceMessage.new(extras: { 'headers' => { 'x-custom' => 'value' } })
    expect(msg.extras['headers']['x-custom']).to eq('value')
  end

  # UTS: rest/unit/TP3h/member-key-combines-ids-0
  it 'TP3h - memberKey combines connectionId and clientId' do
    msg = Ably::Models::PresenceMessage.new(connectionId: 'conn-1', clientId: 'user-1')
    expect(msg.member_key).to eq('conn-1:user-1')

    msg2 = Ably::Models::PresenceMessage.new(connectionId: 'conn-2', clientId: 'user-1')
    expect(msg2.member_key).to eq('conn-2:user-1')

    # Same clientId, different connectionId — different memberKey
    expect(msg.member_key).not_to eq(msg2.member_key)
  end

  # UTS: rest/unit/TP3d/connectionid-from-protocol-message-0
  it 'TP3d - connectionId defaults from ProtocolMessage' do
    protocol_msg = Ably::Models::ProtocolMessage.new(
      action: :presence,
      connectionId: 'proto-conn-1',
      presence: [
        { 'action' => 2, 'clientId' => 'user-1' }
      ]
    )

    # After processing, the PresenceMessage should inherit connectionId
    presence_msg = protocol_msg.presence[0]
    expect(presence_msg.connection_id).to eq('proto-conn-1')
  end

  # UTS: rest/unit/TP3a/id-from-protocol-message-1
  it 'TP3a - id defaults from ProtocolMessage' do
    protocol_msg = Ably::Models::ProtocolMessage.new(
      action: :presence,
      id: 'proto-msg-42',
      presence: [
        { 'action' => 2, 'clientId' => 'alice' },
        { 'action' => 2, 'clientId' => 'bob' }
      ]
    )

    # After processing, presence messages should have derived ids
    expect(protocol_msg.presence[0].id).to eq('proto-msg-42:0')
    expect(protocol_msg.presence[1].id).to eq('proto-msg-42:1')
  end

  # UTS: rest/unit/TP3g/timestamp-from-protocol-message-0
  it 'TP3g - timestamp defaults from ProtocolMessage' do
    protocol_msg = Ably::Models::ProtocolMessage.new(
      action: :presence,
      timestamp: 9999999,
      presence: [
        { 'action' => 2, 'clientId' => 'user-1' }
      ]
    )

    presence_msg = protocol_msg.presence[0]
    expect(as_ms(presence_msg.timestamp)).to eq(9999999)
  end

  # UTS: rest/unit/TP3/presence-from-json-0
  it 'TP3 - PresenceMessage from JSON (wire format)',
     deviation: 'PresenceMessage has no extras attribute (TP3i)' do
    json_data = {
      'id' => 'pm-123',
      'action' => 2,
      'clientId' => 'user-1',
      'connectionId' => 'conn-1',
      'data' => 'hello',
      'encoding' => nil,
      'timestamp' => 1234567890000,
      'extras' => { 'headers' => { 'x-key' => 'x-value' } }
    }

    msg = Ably::Models::PresenceMessage.from_encoded(json_data)

    expect(msg.id).to eq('pm-123')
    expect(msg.action).to eq(presence_action.Enter)
    expect(msg.client_id).to eq('user-1')
    expect(msg.connection_id).to eq('conn-1')
    expect(msg.data).to eq('hello')
    expect(as_ms(msg.timestamp)).to eq(1234567890000)
    expect(msg.extras['headers']['x-key']).to eq('x-value')
  end

  # UTS: rest/unit/TP3/presence-encoded-data-from-json-1
  it 'TP3 - PresenceMessage with encoded data from JSON' do
    test_cases = [
      [nil, 'plain text', 'plain text'],
      ['json', '{"status":"online"}', { 'status' => 'online' }],
      ['base64', 'SGVsbG8=', 'Hello'.b]
    ]

    test_cases.each do |encoding, wire_data, expected_data|
      json_data = {
        'action' => 2,
        'clientId' => 'user-1',
        'data' => wire_data,
        'encoding' => encoding
      }

      msg = Ably::Models::PresenceMessage.from_encoded(json_data)

      expect(msg.data).to eq(expected_data)
      expect(msg.encoding).to be_nil # Encoding consumed
    end
  end

  # UTS: rest/unit/TP3/presence-to-json-2
  it 'TP3 - PresenceMessage to JSON (wire format)' do
    msg = Ably::Models::PresenceMessage.new(
      action: presence_action.Enter,
      clientId: 'user-1',
      data: 'hello',
      extras: { 'headers' => { 'x-key' => 'x-value' } }
    )

    json_data = msg.as_json

    expect(json_data['action']).to eq(2)
    expect(json_data['clientId']).to eq('user-1')
    expect(json_data['data']).to eq('hello')
    expect(json_data['extras']['headers']['x-key']).to eq('x-value')
  end

  # UTS: rest/unit/TP3/null-attributes-omitted-3
  it 'TP3 - Null/missing attributes omitted from serialization' do
    msg = Ably::Models::PresenceMessage.new(action: presence_action.Enter, clientId: 'user-1')

    json_data = msg.as_json

    expect(json_data['action']).to eq(2)
    expect(json_data['clientId']).to eq('user-1')
    expect(json_data['data']).to be_nil
    expect(json_data['encoding']).to be_nil
    expect(json_data['extras']).to be_nil
    expect(json_data['id']).to be_nil
  end

  # UTS: rest/unit/TP4/from-encoded-presence-0
  it 'TP4 - fromEncoded and fromEncodedArray' do
    # fromEncoded — single message
    raw = {
      'action' => 2,
      'clientId' => 'user-1',
      'data' => '{"status":"online"}',
      'encoding' => 'json'
    }

    msg = Ably::Models::PresenceMessage.from_encoded(raw)

    expect(msg.action).to eq(presence_action.Enter)
    expect(msg.client_id).to eq('user-1')
    expect(msg.data).to eq({ 'status' => 'online' })
    expect(msg.encoding).to be_nil

    # fromEncodedArray — array of messages
    raw_array = [
      { 'action' => 2, 'clientId' => 'alice', 'data' => 'hello' },
      { 'action' => 2, 'clientId' => 'bob', 'data' => 'world' }
    ]

    messages = Ably::Models::PresenceMessage.from_encoded_array(raw_array)

    expect(messages.length).to eq(2)
    expect(messages[0].client_id).to eq('alice')
    expect(messages[0].data).to eq('hello')
    expect(messages[1].client_id).to eq('bob')
    expect(messages[1].data).to eq('world')
  end

  # UTS: rest/unit/TP5/presence-message-size-0
  it 'TP5 - PresenceMessage size calculation' do
    # Size includes clientId + data + extras (same formula as TM6)
    msg = Ably::Models::PresenceMessage.new(
      action: presence_action.Enter,
      clientId: 'user-1',
      data: 'hello'
    )

    size = msg.size

    # Size should account for clientId (6 bytes) + data (5 bytes) = 11
    expect(size).to eq(11)

    # Size with object data (JSON-encoded size)
    msg2 = Ably::Models::PresenceMessage.new(
      action: presence_action.Enter,
      clientId: 'u',
      data: { 'key' => 'value' }
    )

    # clientId (1) + JSON-encoded data length
    expect(msg2.size).to be > 1
  end
end
