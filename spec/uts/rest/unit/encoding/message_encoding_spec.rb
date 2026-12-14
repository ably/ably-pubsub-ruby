# frozen_string_literal: true

# Derived from uts/rest/unit/encoding/message_encoding.md in ably/specification.
#
# Spec points: RSL4, RSL4a, RSL4b, RSL4c, RSL4d, RSL6, RSL6a, RSL6b
#
# In Ruby binary data and text are both Strings, told apart by their encoding: bytes are an
# ASCII-8BIT String, and a String the specification calls a String is UTF-8. The section
# "RSL4 - Empty object encoding" carries no Test ID and is not derived.

require 'uts/uts_helper'
require 'base64'
require 'logger'
require 'stringio'

RSpec.describe 'UTS rest/unit/encoding/message_encoding' do
  # ably-common's test-resources directory.
  def fixtures_dir
    File.expand_path('../../../../../core/lib/submodules/ably-common/test-resources', __dir__)
  end

  # A mock that answers every request as a successful publish.
  def publish_mock(captured_requests)
    UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
  end

  # A mock that answers every request with the given history page.
  def history_mock(captured_requests, items)
    UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, items)
      end
    )
  end

  # The specification's parse_json(request.body)[0], or msgpack_decode(request.body)[0].
  #
  # ably-ruby sends a single message as an object rather than an array of one. publish.md
  # allows either, so the object is read as an array of one.
  def published_message(request, binary: false)
    body = binary ? MessagePack.unpack(request.body) : JSON.parse(request.body)
    body.is_a?(Hash) ? body : body[0]
  end

  # bytes([...])
  def bytes(*values)
    values.pack('C*')
  end

  # UTS: rest/unit/RSL4a/string-data-no-encoding-0
  it 'RSL4a - String data encoding' do
    channel_name = "test-RSL4a-#{random_id}"
    captured_requests = []

    mock_http = publish_mock(captured_requests)
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.publish('event', 'plain string data')

    request = captured_requests[0]
    body = published_message(request)

    expect(body['data']).to eq('plain string data')
    expect(body['encoding']).to be_nil
  end

  # UTS: rest/unit/RSL4b/json-object-encoding-0
  it 'RSL4b - JSON object encoding' do
    channel_name = "test-RSL4b-#{random_id}"
    captured_requests = []

    mock_http = publish_mock(captured_requests)
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.publish('event', { 'key' => 'value', 'nested' => { 'a' => 1 } })

    request = captured_requests[0]
    body = published_message(request)

    # Data should be JSON-serialized string
    expect(body['data']).to be_a(String)
    expect(JSON.parse(body['data'])).to eq({ 'key' => 'value', 'nested' => { 'a' => 1 } })
    expect(body['encoding']).to eq('json')
  end

  # UTS: rest/unit/RSL4c/binary-base64-json-protocol-0
  it 'RSL4c - Binary data encoding with JSON protocol' do
    channel_name = "test-RSL4c-#{random_id}"
    captured_requests = []

    mock_http = publish_mock(captured_requests)
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    binary_data = bytes(0x00, 0x01, 0x02, 0xFF, 0xFE)
    channel.publish('event', binary_data)

    request = captured_requests[0]
    body = published_message(request)

    expect(body['encoding']).to eq('base64')
    expect(Base64.decode64(body['data'])).to eq(bytes(0x00, 0x01, 0x02, 0xFF, 0xFE))
  end

  # UTS: rest/unit/RSL4c/binary-direct-msgpack-protocol-1
  it 'RSL4c - Binary data with MessagePack protocol' do
    channel_name = "test-RSL4c-msgpack-#{random_id}"
    captured_requests = []

    mock_http = publish_mock(captured_requests)
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: true)
    channel = client.channels.get(channel_name)

    binary_data = bytes(0x00, 0x01, 0x02, 0xFF, 0xFE)
    channel.publish('event', binary_data)

    request = captured_requests[0]
    body = published_message(request, binary: true)

    # Binary data should be transmitted directly, no base64
    expect(body['data']).to eq(bytes(0x00, 0x01, 0x02, 0xFF, 0xFE))
    expect(body['encoding']).to be_nil
  end

  # UTS: rest/unit/RSL4d/array-json-encoding-0
  it 'RSL4d - Array data encoding' do
    channel_name = "test-RSL4d-#{random_id}"
    captured_requests = []

    mock_http = publish_mock(captured_requests)
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.publish('event', [1, 2, 'three', { 'four' => 4 }])

    request = captured_requests[0]
    body = published_message(request)

    expect(body['encoding']).to eq('json')
    expect(JSON.parse(body['data'])).to eq([1, 2, 'three', { 'four' => 4 }])
  end

  # UTS: rest/unit/RSL6a/decode-base64-to-binary-0
  it 'RSL6a - Decoding base64 data' do
    channel_name = "test-RSL6a-#{random_id}"
    captured_requests = []

    mock_http = history_mock(captured_requests, [
      {
        'id' => 'msg1',
        'name' => 'event',
        'data' => 'AAECAwQ=', # base64 of [0, 1, 2, 3, 4]
        'encoding' => 'base64',
        'timestamp' => 1234567890000
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    history = channel.history
    message = history.items[0]

    expect(message.data).to eq(bytes(0x00, 0x01, 0x02, 0x03, 0x04))
    expect(message.encoding).to be_nil # Encoding consumed after decode
  end

  # UTS: rest/unit/RSL6a/decode-json-to-object-1
  it 'RSL6a - Decoding JSON data' do
    channel_name = "test-RSL6a-json-#{random_id}"
    captured_requests = []

    mock_http = history_mock(captured_requests, [
      {
        'id' => 'msg1',
        'name' => 'event',
        'data' => '{"key":"value","number":42}',
        'encoding' => 'json',
        'timestamp' => 1234567890000
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    history = channel.history
    message = history.items[0]

    expect(message.data).to eq({ 'key' => 'value', 'number' => 42 })
    expect(message.encoding).to be_nil
  end

  # UTS: rest/unit/RSL6a/decode-chained-encodings-2
  it 'RSL6a - Decoding chained encodings' do
    channel_name = "test-RSL6a-chained-#{random_id}"
    captured_requests = []

    # Data: {"key":"value"} -> JSON string -> base64 encoded
    json_string = '{"key":"value"}'
    base64_of_json = Base64.strict_encode64(json_string)

    mock_http = history_mock(captured_requests, [
      {
        'id' => 'msg1',
        'name' => 'event',
        'data' => base64_of_json,
        'encoding' => 'json/base64', # Decode base64 first, then JSON
        'timestamp' => 1234567890000
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    history = channel.history
    message = history.items[0]

    expect(message.data).to eq({ 'key' => 'value' })
    expect(message.encoding).to be_nil
  end

  # UTS: rest/unit/RSL6b/unrecognized-encoding-preserved-0
  it 'RSL6b - Unrecognized encoding preserved' do
    channel_name = "test-RSL6b-#{random_id}"
    captured_requests = []

    mock_http = history_mock(captured_requests, [
      {
        'id' => 'msg1',
        'name' => 'event',
        'data' => 'ZW5jcnlwdGVkLWRhdGEtaGVyZQ==',
        'encoding' => 'custom-encryption/base64',
        'timestamp' => 1234567890000
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    history = channel.history
    message = history.items[0]

    # base64 should be decoded, but custom-encryption is unrecognized
    expect(message.encoding).to eq('custom-encryption')
    # Data should be base64-decoded but not further processed
    expect(message.data.encoding).to eq(Encoding::BINARY) # Result of base64 decode
    expect(message.data).to eq('encrypted-data-here'.b)
  end

  # UTS: rest/unit/RSL6b/no-cipher-delivers-encrypted-1
  it 'RSL6b - An encrypted message is delivered still encrypted without a cipher',
     deviation: 'a failed decryption discards the decoding steps that succeeded' do
    channel_name = "test-RSL6b-#{random_id}"
    captured_requests = []
    captured_logs = []

    # items[0].encrypted from ably-common test-resources/crypto-data-128.json:
    # "The quick brown fox jumped over the lazy dog" encrypted with AES-128-CBC.
    encrypted_data = 'HO4cYSP8LybPYBPZPHQOtmHItcxYdSvcNUC6kXVpMn0VFL+9z2/5tJ6WFbR0SBT1xhFRuJ+MeBGTU3yOY9P5ow=='

    mock_http = history_mock(captured_requests, [
      {
        'id' => 'msg1',
        'name' => 'example',
        'data' => encrypted_data,
        'encoding' => 'utf-8/cipher+aes-128-cbc/base64',
        'timestamp' => 1234567890000
      }
    ])

    # The specification's logHandler: a Ruby Logger whose formatter records each entry.
    logger = ::Logger.new(StringIO.new)
    logger.formatter = lambda do |severity, _time, _progname, message|
      captured_logs << { level: severity, message: message }
      ''
    end

    client = rest_client(mock_http, key: 'appId.keyId:keySecret', logger: logger)
    channel = client.channels.get(channel_name) # no cipher

    history = channel.history
    message = history.items[0]

    # The base64 step is decoded; the cipher step cannot be, so it and the steps
    # before it stay in the encoding and the payload stays encrypted.
    expect(message.data.encoding).to eq(Encoding::BINARY)
    expect(message.data).to eq(Base64.decode64(encrypted_data))
    expect(message.encoding).to eq('utf-8/cipher+aes-128-cbc')

    expect(captured_logs.any? { |log| log[:level] == 'ERROR' }).to be(true)
  end

  # UTS: rest/unit/RSL6/msgpack-binary-stays-binary-0
  it 'RSL6 - Decoding binary data from MessagePack response' do
    channel_name = "test-RSL6-msgpack-binary-#{random_id}"

    # Construct a msgpack response where the data field uses the msgpack
    # bin type (raw bytes), NOT the str type.
    binary_payload = bytes(0x48, 0x65, 0x6C, 0x6C, 0x6F) # "Hello" as bytes — valid UTF-8

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(
          200,
          MessagePack.pack([{ 'name' => 'event', 'data' => binary_payload }]), # data as msgpack bin type
          { 'Content-Type' => 'application/x-msgpack' }
        )
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: true)
    channel = client.channels.get(channel_name)

    history = channel.history
    message = history.items[0]

    # Binary data must remain binary, NOT be converted to a string
    expect(message.data.encoding).to eq(Encoding::BINARY)
    expect(message.data).to eq(bytes(0x48, 0x65, 0x6C, 0x6C, 0x6F))
    expect(message.encoding).to be_nil
  end

  # UTS: rest/unit/RSL6/msgpack-string-stays-string-1
  it 'RSL6 - Decoding string data from MessagePack response' do
    channel_name = "test-RSL6-msgpack-string-#{random_id}"

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(
          200,
          MessagePack.pack([{ 'name' => 'event', 'data' => 'Hello World' }]), # data as msgpack str type
          { 'Content-Type' => 'application/x-msgpack' }
        )
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: true)
    channel = client.channels.get(channel_name)

    history = channel.history
    message = history.items[0]

    expect(message.data).to be_a(String)
    expect(message.data.encoding).to eq(Encoding::UTF_8)
    expect(message.data).to eq('Hello World')
    expect(message.encoding).to be_nil
  end

  # UTS: rest/unit/RSL4/encoding-fixtures-ably-common-0
  it 'RSL4 - Encoding fixtures from ably-common',
     deviation: 'binary data is Base64-encoded with MIME line breaks and a trailing newline' do
    # UTS SPEC ERROR: the specification loads "encoding.json", with input_data,
    # expected_wire_data, expected_encoding and use_binary_protocol fields. ably-common has
    # no such file; messages-encoding.json, the fixture RSL6a1 names, holds the same
    # payloads, each with its wire data and encoding for the JSON protocol, so it is driven
    # in the encode direction instead. See deviations.md.
    encoding_fixtures = JSON.parse(File.read(File.join(fixtures_dir, 'messages-encoding.json')))['messages']

    encoding_fixtures.each do |fixture|
      input_data = if fixture['expectedHexValue']
        [fixture['expectedHexValue']].pack('H*')
      else
        fixture['expectedValue']
      end
      use_binary_protocol = false # The fixture's wire values are those of the JSON protocol

      channel_name = "test-RSL4-fixture-#{random_id}"
      captured_requests = []

      mock_http = publish_mock(captured_requests)
      client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: use_binary_protocol)
      channel = client.channels.get(channel_name)

      # Publish with input data
      channel.publish('event', input_data)

      # Verify encoded format
      request = captured_requests[0]
      body = published_message(request, binary: use_binary_protocol)

      expect(body['data']).to eq(fixture['data'])
      expect(body['encoding']).to eq(fixture['encoding'])
    end
  end

  # UTS: rest/unit/RSL4/null-data-no-encoding-1
  it 'RSL4 - Null data encoding' do
    channel_name = "test-RSL4-null-#{random_id}"
    captured_requests = []

    mock_http = publish_mock(captured_requests)
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.publish('event', nil)

    request = captured_requests[0]
    body = published_message(request)

    expect(body['data']).to be_nil
    expect(body['encoding']).to be_nil
  end

  # UTS: rest/unit/RSL4a/number-type-rejected-1
  it 'RSL4a - Number data type rejected' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(201, { 'serials' => ['s1'] }) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get('test')

    expect { channel.publish('event', 42) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error).not_to be_nil
    }
  end

  # UTS: rest/unit/RSL4a/boolean-type-rejected-2
  it 'RSL4a - Boolean data type rejected' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(201, { 'serials' => ['s1'] }) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get('test')

    expect { channel.publish('event', true) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error).not_to be_nil
    }
  end

  # UTS: rest/unit/RSL6/decode-utf8-base64-data-2
  it 'RSL6 - Decoding UTF-8 encoded data' do
    channel_name = "test-RSL6-utf8-#{random_id}"
    captured_requests = []

    mock_http = history_mock(captured_requests, [
      {
        'id' => 'msg1',
        'name' => 'event',
        'data' => 'SGVsbG8gV29ybGQ=', # base64 of UTF-8 "Hello World"
        'encoding' => 'utf-8/base64',
        'timestamp' => 1234567890000
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    history = channel.history
    message = history.items[0]

    expect(message.data).to eq('Hello World')
    expect(message.data).to be_a(String)
    expect(message.data.encoding).to eq(Encoding::UTF_8)
    expect(message.encoding).to be_nil
  end

  # UTS: rest/unit/RSL6/complex-chained-encoding-3
  it 'RSL6 - Complex chained encoding' do
    channel_name = "test-RSL6-complex-#{random_id}"
    captured_requests = []

    # Create data: object -> JSON -> UTF-8 bytes -> base64
    original_object = { 'status' => 'active', 'count' => 5 }
    json_string = JSON.generate(original_object)
    utf8_bytes = json_string.encode(Encoding::UTF_8).b
    base64_data = Base64.strict_encode64(utf8_bytes)

    mock_http = history_mock(captured_requests, [
      {
        'id' => 'msg1',
        'name' => 'event',
        'data' => base64_data,
        'encoding' => 'json/utf-8/base64',
        'timestamp' => 1234567890000
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    history = channel.history
    message = history.items[0]

    # Should decode: base64 -> utf-8 -> json
    expect(message.data).to eq({ 'status' => 'active', 'count' => 5 })
    expect(message.encoding).to be_nil
  end

  # UTS: rest/unit/RSL4/json-protocol-content-type-2
  it 'RSL4 - JSON protocol uses correct Content-Type' do
    channel_name = "test-RSL4-json-ct-#{random_id}"
    captured_requests = []

    mock_http = publish_mock(captured_requests)
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.publish('event', 'test')

    request = captured_requests[0]
    expect(request.headers['Content-Type']).to eq('application/json')
    expect(request.headers['Accept']).to eq('application/json')
  end

  # UTS: rest/unit/RSL4/msgpack-protocol-content-type-3
  it 'RSL4 - MessagePack protocol uses correct Content-Type' do
    channel_name = "test-RSL4-msgpack-ct-#{random_id}"
    captured_requests = []

    mock_http = publish_mock(captured_requests)
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: true)
    channel = client.channels.get(channel_name)

    channel.publish('event', 'test')

    request = captured_requests[0]
    expect(request.headers['Content-Type']).to eq('application/x-msgpack')
    expect(request.headers['Accept']).to eq('application/x-msgpack')
  end

  # UTS: rest/unit/RSL4/empty-string-no-encoding-4
  it 'RSL4 - Empty string encoding' do
    channel_name = "test-RSL4-empty-str-#{random_id}"
    captured_requests = []

    mock_http = publish_mock(captured_requests)
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.publish('event', '')

    request = captured_requests[0]
    body = published_message(request)

    expect(body['data']).to eq('')
    expect(body['encoding']).to be_nil
  end

  # UTS: rest/unit/RSL4/empty-array-json-encoding-5
  it 'RSL4 - Empty array encoding' do
    channel_name = "test-RSL4-empty-arr-#{random_id}"
    captured_requests = []

    mock_http = publish_mock(captured_requests)
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.publish('event', [])

    request = captured_requests[0]
    body = published_message(request)

    expect(body['encoding']).to eq('json')
    expect(JSON.parse(body['data'])).to eq([])
  end
end
