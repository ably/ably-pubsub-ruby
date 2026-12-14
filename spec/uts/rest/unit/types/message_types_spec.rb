# frozen_string_literal: true

# Derived from uts/rest/unit/types/message_types.md in ably/specification.
#
# Spec points: TM1, TM2, TM3, TM4, TM2a, TM2b, TM2c, TM2d, TM2e, TM2f, TM2g, TM2h, TM2i
#
# Message is Ably::Models::Message, built from a Hash with the wire (camelCase) attribute
# names; TM4's two constructors are that one Hash constructor. TM3's fromEncoded is
# Message.from_encoded. TM2f timestamp reads back as a Ruby Time; the tests compare it in
# milliseconds since the epoch.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/types/message_types' do
  # UTS: rest/unit/TM2a/message-attributes-0
  it 'TM2a-TM2i - Message attributes' do
    # UTS SPEC ERROR: the labels below are the specification's. features.md has name as
    # TM2g, data TM2d, clientId TM2b, connectionId TM2c, encoding TM2e, extras TM2i and
    # serial TM2r; TM2h is connectionKey. See deviations.md.

    # TM2a - id attribute
    message = Ably::Models::Message.new(id: 'unique-id')
    expect(message.id).to eq('unique-id')

    # TM2b - name attribute
    message = Ably::Models::Message.new(name: 'event-name')
    expect(message.name).to eq('event-name')

    # TM2c - data attribute
    message = Ably::Models::Message.new(data: 'string-data')
    expect(message.data).to eq('string-data')

    message = Ably::Models::Message.new(data: { 'key' => 'value' })
    expect(message.data).to eq({ 'key' => 'value' })

    message = Ably::Models::Message.new(data: [0x01, 0x02].pack('C*'))
    expect(message.data).to eq([0x01, 0x02].pack('C*'))

    # TM2d - clientId attribute
    message = Ably::Models::Message.new(clientId: 'message-client')
    expect(message.client_id).to eq('message-client')

    # TM2e - connectionId attribute
    message = Ably::Models::Message.new(connectionId: 'conn-id')
    expect(message.connection_id).to eq('conn-id')

    # TM2f - timestamp attribute
    message = Ably::Models::Message.new(timestamp: 1234567890000)
    expect(as_ms(message.timestamp)).to eq(1234567890000)

    # TM2g - encoding attribute
    message = Ably::Models::Message.new(encoding: 'json/base64')
    expect(message.encoding).to eq('json/base64')

    # TM2h - extras attribute
    message = Ably::Models::Message.new(extras: {
      'push' => { 'notification' => { 'title' => 'Hello' } }
    })
    expect(message.extras['push']['notification']['title']).to eq('Hello')

    # TM2i - serial attribute (server-assigned)
    # Serial is typically read-only from server responses
  end

  # UTS: rest/unit/TM3/from-encoded-deserialization-0
  it 'TM3 - fromEncoded / fromEncodedArray' do
    json_data = {
      'id' => 'msg-123',
      'name' => 'test-event',
      'data' => 'hello world',
      'clientId' => 'sender-client',
      'connectionId' => 'conn-456',
      'timestamp' => 1234567890000,
      'encoding' => nil,
      'extras' => { 'headers' => { 'x-custom' => 'value' } }
    }

    message = Ably::Models::Message.from_encoded(json_data)

    expect(message.id).to eq('msg-123')
    expect(message.name).to eq('test-event')
    expect(message.data).to eq('hello world')
    expect(message.client_id).to eq('sender-client')
    expect(message.connection_id).to eq('conn-456')
    expect(as_ms(message.timestamp)).to eq(1234567890000)
    expect(message.extras['headers']['x-custom']).to eq('value')
  end

  # UTS: rest/unit/TM3/from-encoded-decodes-encoding-1
  it 'TM3 - fromEncoded decodes encoding field' do
    test_cases = [
      [nil, 'plain text', 'plain text'],
      ['json', '{"key":"value"}', { 'key' => 'value' }],
      ['base64', 'SGVsbG8=', 'Hello'.b],
      ['json/base64', 'eyJrIjoidiJ9', { 'k' => 'v' }]
    ]

    test_cases.each do |encoding, wire_data, expected_data|
      json_data = {
        'id' => 'msg',
        'name' => 'event',
        'data' => wire_data,
        'encoding' => encoding
      }

      message = Ably::Models::Message.from_encoded(json_data)

      expect(message.data).to eq(expected_data)
      expect(message.encoding).to be_nil # Encoding consumed
    end
  end

  # UTS: rest/unit/TM4/message-constructors-0
  it 'TM4 - Message constructors' do
    # constructor(name, data)
    message = Ably::Models::Message.new(name: 'event-name', data: 'payload')
    expect(message.name).to eq('event-name')
    expect(message.data).to eq('payload')
    expect(message.client_id).to be_nil

    # constructor(name, data, clientId)
    message = Ably::Models::Message.new(name: 'event-name', data: 'payload', clientId: 'client-1')
    expect(message.name).to eq('event-name')
    expect(message.data).to eq('payload')
    expect(message.client_id).to eq('client-1')

    # Both name and data are nullable
    message = Ably::Models::Message.new(name: nil, data: nil)
    expect(message.name).to be_nil
    expect(message.data).to be_nil
  end

  # UTS: rest/unit/TM/null-missing-attributes-0
  it 'TM - Null/missing attributes',
     deviation: 'Message#id and #timestamp raise for a message with no ProtocolMessage' do
    # Minimal message
    message = Ably::Models::Message.new({})

    # All optional attributes should be null/undefined
    expect(message.id).to be_nil
    expect(message.name).to be_nil
    expect(message.data).to be_nil
    expect(message.client_id).to be_nil
    expect(message.timestamp).to be_nil
  end

  # UTS: rest/unit/TM/message-with-extras-1
  it 'TM - Message with extras' do
    # Push notification extras
    message = Ably::Models::Message.new(
      name: 'push-event',
      data: 'payload',
      extras: {
        'push' => {
          'notification' => {
            'title' => 'New Message',
            'body' => 'You have a new notification'
          },
          'data' => {
            'customKey' => 'customValue'
          }
        }
      }
    )

    expect(message.extras['push']['notification']['title']).to eq('New Message')
    expect(message.extras['push']['data']['customKey']).to eq('customValue')
  end
end
