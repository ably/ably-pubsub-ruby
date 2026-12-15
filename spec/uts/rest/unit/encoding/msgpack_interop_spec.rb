# frozen_string_literal: true

# Derived from uts/rest/unit/encoding/msgpack_interop.md in ably/specification.
#
# Spec points: RSL6a3
#
# Message.fromMap is Message.from_encoded. The specification's
# message.toMap(useBinaryProtocol: true) is the encoding a publish applies on the binary
# protocol: a copy of the message encoded with a binary-protocol client's encoders, as the
# wire-ready Hash #as_json gives. In Ruby binary data and text are both Strings, told apart
# by their encoding.

require 'uts/uts_helper'
require 'base64'

RSpec.describe 'UTS rest/unit/encoding/msgpack_interop' do
  def fixtures
    path = File.expand_path(
      '../../../../../core/lib/submodules/ably-common/test-resources/msgpack_test_fixtures.json',
      __dir__
    )
    JSON.parse(File.read(path))
  end

  # The specification's message.toMap(useBinaryProtocol: true).
  def to_map_binary(message)
    mock_http = UTS::MockHttpClient.new(on_connection_attempt: ->(conn) { conn.respond_with_success })
    client = rest_client(mock_http, use_binary_protocol: true)
    Ably::Models::Message.new(message.as_json).tap do |copy|
      copy.encode(client.encoders, {})
    end.as_json
  end

  # UTS: rest/unit/RSL6a3/msgpack-fixtures-decode-0
  it 'RSL6a3 - Decode binary-encoded protocol messages using interop fixtures' do
    fixtures.each do |fixture|
      # 1. Decode the msgpack ProtocolMessage
      msgpack_bytes = Base64.decode64(fixture['msgpack'])
      protocol_message = MessagePack.unpack(msgpack_bytes)

      # 2. Extract the first (only) message
      wire_message = protocol_message['messages'][0]

      # 3. Build the expected data
      case fixture['type']
      when 'string'
        expected = if fixture['numRepeat'] > 0
          fixture['data'] * fixture['numRepeat'] # repeat string
        else
          fixture['data']
        end
      when 'binary'
        raw_string = fixture['data'] * fixture['numRepeat']
        expected = raw_string.encode(Encoding::UTF_8).b # byte array
      when 'jsonArray', 'jsonObject'
        expected = fixture['data'] # native array or map
      end

      # 4. Decode the wire message using the standard decoding pipeline
      message = Ably::Models::Message.from_encoded(wire_message)

      # 5. Verify
      expect(message.data).to eq(expected), "fixture #{fixture['name']}"
      case fixture['type']
      when 'string'
        expect(message.data.encoding).to eq(Encoding::UTF_8), "fixture #{fixture['name']}"
      when 'binary'
        expect(wire_message['encoding']).to eq('base64')
        expect(message.data.encoding).to eq(Encoding::BINARY), "fixture #{fixture['name']}"
      else
        expect(wire_message['encoding']).to eq('json')
      end
      expect(message.encoding).to be_nil # all encoding consumed
    end
  end

  # UTS: rest/unit/RSL6a3/msgpack-fixtures-round-trip-1
  it 'RSL6a3 - Re-encode decoded messages back to msgpack (round-trip)' do
    fixtures.each do |fixture|
      # 1. Decode the original
      msgpack_bytes = Base64.decode64(fixture['msgpack'])
      protocol_message = MessagePack.unpack(msgpack_bytes)
      wire_message = protocol_message['messages'][0]

      # 2. Decode to a Message
      message = Ably::Models::Message.from_encoded(wire_message)

      # 3. Re-encode the message for msgpack wire format
      re_encoded = to_map_binary(message)

      # 4. Wrap in a ProtocolMessage and serialize
      re_pm = { 'messages' => [re_encoded], 'msgSerial' => 0 }
      re_bytes = MessagePack.pack(re_pm)

      # 5. Deserialize and decode again
      re_pm2 = MessagePack.unpack(re_bytes)
      re_message = Ably::Models::Message.from_encoded(re_pm2['messages'][0])

      # 6. Verify round-trip
      expect(re_message.data).to eq(message.data), "fixture #{fixture['name']}"
      expect(re_message.encoding).to be_nil
    end
  end
end
