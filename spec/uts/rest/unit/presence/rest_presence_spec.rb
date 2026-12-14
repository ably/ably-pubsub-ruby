# frozen_string_literal: true

# Derived from uts/rest/unit/presence/rest_presence.md in ably/specification.
#
# Spec points: RSL3, RSP1, RSP1a, RSP1b, RSP3, RSP3a1, RSP3a2, RSP3a3, RSP4, RSP4a,
# RSP4b1, RSP4b2, RSP4b3, RSP5

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/presence/rest_presence' do
  # The specification's MockHttpClient whose onRequest appends each request to
  # +captured_requests+ and answers it with +status+, +body+ and +headers+.
  def capturing_mock(captured_requests, status, body, headers = {})
    UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(status, body, headers)
      end
    )
  end

  # RSP1, RSL3 - RestPresence object associated with channel

  # UTS: rest/unit/RSP1a/presence-channel-attribute-0
  it 'RSP1a, RSL3 - Presence accessible via RestChannel#presence' do
    channel_name = "test-RSP1a-#{random_id}"
    mock_http = capturing_mock([], 200, [])
    client = rest_client(mock_http)
    channel = client.channels.get(channel_name)

    presence = channel.presence

    expect(presence).to be_a(Ably::PubSub::Http::Presence)
    expect(presence.channel.name).to eq(channel_name)
  end

  # UTS: rest/unit/RSP1b/same-instance-returned-0
  it 'RSP1b - Same presence object returned for same channel' do
    channel_name = "test-RSP1b-#{random_id}"
    mock_http = capturing_mock([], 200, [])
    client = rest_client(mock_http)
    channel = client.channels.get(channel_name)

    first = channel.presence
    second = channel.presence

    expect(second).to be(first)
  end

  # RSP3 - RestPresence#get

  # UTS: rest/unit/RSP3a/get-request-endpoint-0
  it 'RSP3a - Get sends GET request to presence endpoint' do
    channel_name = "test-RSP3a-#{random_id}"
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        req.respond_with(200, [
          { 'action' => 1, 'clientId' => 'client1', 'data' => 'hello' },
          { 'action' => 1, 'clientId' => 'client2', 'data' => 'world' }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.get

    expect(request_count).to eq(1)
    expect(captured_requests[0].method).to eq('GET')
    expect(captured_requests[0].url.path).to eq("/channels/#{URI.encode_www_form_component(channel_name)}/presence")
    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items).to all(be_a(Ably::Models::PresenceMessage))
    expect(result.items.length).to eq(2)
  end

  # UTS: rest/unit/RSP3b/get-returns-presence-messages-0
  it 'RSP3b - Get returns PresenceMessage objects' do
    channel_name = "test-RSP3b-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      {
        'action' => 1,
        'clientId' => 'user123',
        'connectionId' => 'conn456',
        'data' => 'status data',
        'encoding' => nil,
        'timestamp' => 1234567890000
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.get

    expect(result.items.length).to eq(1)
    expect(result.items[0]).to be_a(Ably::Models::PresenceMessage)
    expect(result.items[0].action).to eq(Ably::Models::PresenceMessage::ACTION.Present)
    expect(result.items[0].client_id).to eq('user123')
    expect(result.items[0].connection_id).to eq('conn456')
    expect(result.items[0].data).to eq('status data')
    # The timestamp is a Time, the Ruby rendering of the specification's DateTime.
    expect(result.items[0].timestamp).to eq(Time.at(0, 1234567890000, :millisecond))
  end

  # UTS: rest/unit/RSP3c/get-empty-members-0
  it 'RSP3c - Get with no members returns empty list' do
    channel_name = "test-RSP3c-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.get

    expect(result.items).to be_a(Array)
    expect(result.items.length).to eq(0)
    expect(result.has_next?).to be(false)
  end

  # UTS: rest/unit/RSP3a1/get-limit-parameter-0
  it 'RSP3a1a - Get with limit parameter' do
    channel_name = "test-RSP3a1a-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      { 'action' => 1, 'clientId' => 'client1' },
      { 'action' => 1, 'clientId' => 'client2' }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.get(limit: 50)

    expect(captured_requests[0].url.query_params['limit']).to eq('50')
  end

  # UTS: rest/unit/RSP3a1/get-limit-default-100-1
  it 'RSP3a1b - Get limit defaults to 100' do
    channel_name = "test-RSP3a1b-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.get

    # The specification accepts either an absent limit or "100". ably-ruby sends "100".
    expect(captured_requests[0].url.query_params['limit']).to eq('100')
  end

  # UTS: rest/unit/RSP3a1/get-limit-max-1000-2
  it 'RSP3a1c - Get limit maximum is 1000' do
    channel_name = "test-RSP3a1c-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.get(limit: 1000)

    expect(captured_requests[0].url.query_params['limit']).to eq('1000')
  end

  # UTS: rest/unit/RSP3a2/get-clientid-filter-0
  it 'RSP3a2 - Get with clientId filter' do
    channel_name = "test-RSP3a2-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      { 'action' => 1, 'clientId' => 'specific-client', 'data' => 'filtered' }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.get(client_id: 'specific-client')

    expect(captured_requests[0].url.query_params['clientId']).to eq('specific-client')
  end

  # UTS: rest/unit/RSP3a3/get-connectionid-filter-0
  it 'RSP3a3 - Get with connectionId filter' do
    channel_name = "test-RSP3a3-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      { 'action' => 1, 'clientId' => 'client1', 'connectionId' => 'conn123' }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.get(connection_id: 'conn123')

    expect(captured_requests[0].url.query_params['connectionId']).to eq('conn123')
  end

  # UTS: rest/unit/RSP3/get-multiple-filters-0
  it 'RSP3 - Get with multiple filters' do
    channel_name = "test-RSP3-multi-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.get(
      limit: 25,
      client_id: 'user1',
      connection_id: 'conn1'
    )

    expect(captured_requests[0].url.query_params['limit']).to eq('25')
    expect(captured_requests[0].url.query_params['clientId']).to eq('user1')
    expect(captured_requests[0].url.query_params['connectionId']).to eq('conn1')
  end

  # RSP4 - RestPresence#history

  # UTS: rest/unit/RSP4a/history-request-endpoint-0
  it 'RSP4a - History sends GET request to presence history endpoint' do
    channel_name = "test-RSP4a-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      { 'action' => 2, 'clientId' => 'client1', 'data' => 'entered' },
      { 'action' => 3, 'clientId' => 'client1', 'data' => 'left' }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.history

    expect(captured_requests[0].method).to eq('GET')
    expect(captured_requests[0].url.path).to eq("/channels/#{URI.encode_www_form_component(channel_name)}/presence/history")
    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items).to all(be_a(Ably::Models::PresenceMessage))
  end

  # UTS: rest/unit/RSP4a/history-returns-paginated-1
  it 'RSP4a - History returns PaginatedResult of PresenceMessage' do
    channel_name = "test-RSP4a-result-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      { 'action' => 2, 'clientId' => 'user1', 'data' => 'd1', 'timestamp' => 1000 },
      { 'action' => 3, 'clientId' => 'user1', 'data' => 'd2', 'timestamp' => 2000 },
      { 'action' => 4, 'clientId' => 'user1', 'data' => 'd3', 'timestamp' => 3000 }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.history

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items).to all(be_a(Ably::Models::PresenceMessage))
    expect(result.items.length).to eq(3)
    expect(result.items[0].action).to eq(Ably::Models::PresenceMessage::ACTION.Enter)
    expect(result.items[1].action).to eq(Ably::Models::PresenceMessage::ACTION.Leave)
    expect(result.items[2].action).to eq(Ably::Models::PresenceMessage::ACTION.Update)
  end

  # UTS: rest/unit/RSP4b1/history-start-parameter-0
  it 'RSP4b1a - History with start parameter' do
    channel_name = "test-RSP4b1a-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    start_time = 1609459200000 # 2021-01-01 00:00:00 UTC

    client.channels.get(channel_name).presence.history(start: start_time)

    expect(captured_requests[0].url.query_params['start']).to eq('1609459200000')
  end

  # UTS: rest/unit/RSP4b1/history-end-parameter-1
  it 'RSP4b1b - History with end parameter' do
    channel_name = "test-RSP4b1b-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    end_time = 1609545600000 # 2021-01-02 00:00:00 UTC

    client.channels.get(channel_name).presence.history(end: end_time)

    expect(captured_requests[0].url.query_params['end']).to eq('1609545600000')
  end

  # UTS: rest/unit/RSP4b1/history-start-end-params-2
  it 'RSP4b1c - History with start and end parameters' do
    channel_name = "test-RSP4b1c-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    start_time = 1609459200000
    end_time = 1609545600000

    client.channels.get(channel_name).presence.history(
      start: start_time,
      end: end_time
    )

    expect(captured_requests[0].url.query_params['start']).to eq('1609459200000')
    expect(captured_requests[0].url.query_params['end']).to eq('1609545600000')
  end

  # UTS: rest/unit/RSP4b1/history-datetime-objects-3
  it 'RSP4b1d - History accepts DateTime objects for start/end' do
    channel_name = "test-RSP4b1d-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    start_datetime = Time.utc(2021, 1, 1, 0, 0, 0)

    client.channels.get(channel_name).presence.history(start: start_datetime)

    expect(captured_requests[0].url.query_params['start']).to eq('1609459200000')
  end

  # UTS: rest/unit/RSP4b2/history-direction-backwards-default-0
  it 'RSP4b2a - History with direction backwards (default)' do
    channel_name = "test-RSP4b2a-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.history

    # The specification accepts either an absent direction or "backwards". ably-ruby sends
    # "backwards".
    expect(captured_requests[0].url.query_params['direction']).to eq('backwards')
  end

  # UTS: rest/unit/RSP4b2/history-direction-forwards-1
  it 'RSP4b2b - History with direction forwards' do
    channel_name = "test-RSP4b2b-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.history(direction: 'forwards')

    expect(captured_requests[0].url.query_params['direction']).to eq('forwards')
  end

  # UTS: rest/unit/RSP4b2/history-direction-backwards-explicit-2
  it 'RSP4b2c - History with direction backwards explicit' do
    channel_name = "test-RSP4b2c-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.history(direction: 'backwards')

    expect(captured_requests[0].url.query_params['direction']).to eq('backwards')
  end

  # UTS: rest/unit/RSP4b3/history-limit-parameter-0
  it 'RSP4b3a - History with limit parameter' do
    channel_name = "test-RSP4b3a-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.history(limit: 50)

    expect(captured_requests[0].url.query_params['limit']).to eq('50')
  end

  # UTS: rest/unit/RSP4b3/history-limit-default-100-1
  it 'RSP4b3b - History limit defaults to 100' do
    channel_name = "test-RSP4b3b-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.history

    # The specification accepts either an absent limit or "100". ably-ruby sends "100".
    expect(captured_requests[0].url.query_params['limit']).to eq('100')
  end

  # UTS: rest/unit/RSP4b3/history-limit-max-1000-2
  it 'RSP4b3c - History limit maximum is 1000' do
    channel_name = "test-RSP4b3c-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.history(limit: 1000)

    expect(captured_requests[0].url.query_params['limit']).to eq('1000')
  end

  # UTS: rest/unit/RSP4/history-all-parameters-0
  it 'RSP4 - History with all parameters' do
    channel_name = "test-RSP4-all-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.history(
      start: 1609459200000,
      end: 1609545600000,
      direction: 'forwards',
      limit: 50
    )

    expect(captured_requests[0].url.query_params['start']).to eq('1609459200000')
    expect(captured_requests[0].url.query_params['end']).to eq('1609545600000')
    expect(captured_requests[0].url.query_params['direction']).to eq('forwards')
    expect(captured_requests[0].url.query_params['limit']).to eq('50')
  end

  # RSP5 - Presence message decoding

  # UTS: rest/unit/RSP5/decode-string-data-0
  it 'RSP5a - String data decoded as string' do
    channel_name = "test-RSP5a-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      { 'action' => 1, 'clientId' => 'c1', 'data' => 'plain string data' }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.get

    expect(result.items[0].data).to eq('plain string data')
    expect(result.items[0].data).to be_a(String)
    expect(result.items[0].data.encoding).to eq(Encoding::UTF_8)
  end

  # UTS: rest/unit/RSP5/decode-json-data-1
  it 'RSP5b - JSON encoded data decoded to object' do
    channel_name = "test-RSP5b-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      {
        'action' => 1,
        'clientId' => 'c1',
        'data' => '{"status":"online","count":42}',
        'encoding' => 'json'
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.get

    expect(result.items[0].data).to be_a(Hash)
    expect(result.items[0].data['status']).to eq('online')
    expect(result.items[0].data['count']).to eq(42)
    expect(result.items[0].encoding).to be_nil
  end

  # UTS: rest/unit/RSP5/decode-base64-binary-2
  it 'RSP5c - Base64 encoded data decoded to binary' do
    channel_name = "test-RSP5c-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      {
        'action' => 1,
        'clientId' => 'c1',
        'data' => 'SGVsbG8gV29ybGQ=', # "Hello World" in base64
        'encoding' => 'base64'
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.get

    # Binary data is a String with the BINARY (ASCII-8BIT) encoding in Ruby.
    expect(result.items[0].data.encoding).to eq(Encoding::BINARY)
    expect(result.items[0].data).to eq('Hello World'.b)
    expect(result.items[0].encoding).to be_nil
  end

  # UTS: rest/unit/RSP5/decode-msgpack-binary-3
  it 'RSP5 - Binary presence data decoded from MessagePack response' do
    channel_name = "test-RSP5-msgpack-binary-#{random_id}"

    # Binary payload using msgpack bin type (valid UTF-8 bytes)
    binary_payload = [0x73, 0x6F, 0x6D, 0x65, 0x20, 0x64, 0x61, 0x74, 0x61].pack('C*') # "some data"

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200,
                         MessagePack.pack([{ 'action' => 1, 'clientId' => 'client1', 'data' => binary_payload }]),
                         'Content-Type' => 'application/x-msgpack')
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: true)

    result = client.channels.get(channel_name).presence.get

    # Binary data must remain binary, NOT be converted to a string
    expect(result.items[0].data.encoding).to eq(Encoding::BINARY)
    expect(result.items[0].data).to eq([0x73, 0x6F, 0x6D, 0x65, 0x20, 0x64, 0x61, 0x74, 0x61].pack('C*'))
    expect(result.items[0].encoding).to be_nil
  end

  # UTS: rest/unit/RSP5/decode-utf8-data-4
  it 'RSP5d - UTF-8 encoded data decoded correctly' do
    channel_name = "test-RSP5d-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      {
        'action' => 1,
        'clientId' => 'c1',
        'data' => 'SGVsbG8gV29ybGQ=', # base64 of UTF-8 bytes
        'encoding' => 'utf-8/base64'
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.get

    expect(result.items[0].data).to eq('Hello World')
    expect(result.items[0].data).to be_a(String)
    expect(result.items[0].data.encoding).to eq(Encoding::UTF_8)
  end

  # UTS: rest/unit/RSP5/decode-chained-encoding-5
  it 'RSP5e - Chained encoding decoded in order' do
    channel_name = "test-RSP5e-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      {
        'action' => 1,
        'clientId' => 'c1',
        'data' => 'eyJrZXkiOiJ2YWx1ZSJ9', # base64 of {"key":"value"}
        'encoding' => 'json/base64'
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.get

    # Decoding order: base64 first, then json
    expect(result.items[0].data).to be_a(Hash)
    expect(result.items[0].data['key']).to eq('value')
  end

  # UTS: rest/unit/RSP5/decode-history-messages-6
  it 'RSP5f - History messages also decoded' do
    channel_name = "test-RSP5f-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      {
        'action' => 2,
        'clientId' => 'c1',
        'data' => '{"event":"entered"}',
        'encoding' => 'json'
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.history

    expect(result.items[0].data).to be_a(Hash)
    expect(result.items[0].data['event']).to eq('entered')
  end

  # UTS: rest/unit/RSP5/decode-cipher-channel-7
  it 'RSP5g - Cipher decoding with channel options' do
    channel_name = "test-RSP5g-#{random_id}"
    captured_requests = []
    cipher_key = Base64.strict_decode64('WUP6u0K7MXI5Zeo0VppPwg==')

    # Canonical ably-common fixture (test-resources/crypto-data-128.json): the encryption of
    # the JSON object {"example":{"json":"Object"}} under the key above. 48 bytes: 16-byte IV
    # followed by two ciphertext blocks.
    encrypted_data = 'HO4cYSP8LybPYBPZPHQOtuD53yrD3YV3NBoTEYBh4U0N1QXHbtkfsDfTspKeLQFt'

    mock_http = capturing_mock(captured_requests, 200, [
      {
        'action' => 1,
        'clientId' => 'c1',
        'data' => encrypted_data,
        'encoding' => 'json/utf-8/cipher+aes-128-cbc/base64'
      }
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name, cipher: { key: cipher_key, algorithm: 'aes', mode: 'cbc' })

    result = channel.presence.get

    expect(result.items[0].data).to be_a(Hash)
    # Decryption applied based on cipher+aes-128-cbc encoding, then JSON decoding
    expect(result.items[0].data['example']['json']).to eq('Object')
  end

  # Pagination

  # UTS: rest/unit/RSP3/get-pagination-link-header-1
  it 'RSP_Pagination_1 - Get returns paginated result with Link header' do
    channel_name = "test-RSP-pagination1-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(
      captured_requests, 200,
      [
        { 'action' => 1, 'clientId' => 'client1' },
        { 'action' => 1, 'clientId' => 'client2' }
      ],
      'Link' => "</channels/#{channel_name}/presence?page=2>; rel=\"next\""
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.get

    expect(result.items.length).to eq(2)
    expect(result.has_next?).to be(true)
  end

  # UTS: rest/unit/RSP3/get-pagination-next-page-2
  it 'RSP_Pagination_2 - Get next page fetches from Link URL',
     deviation: 'PaginatedResult#next raises ArgumentError for a Link URL that is not ./-relative' do
    channel_name = "test-RSP-pagination2-#{random_id}"
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1

        if request_count == 1
          req.respond_with(200,
                           [{ 'action' => 1, 'clientId' => 'client1' }],
                           'Link' => "</channels/#{channel_name}/presence?page=2>; rel=\"next\"")
        else
          req.respond_with(200, [{ 'action' => 1, 'clientId' => 'client2' }])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    page1 = client.channels.get(channel_name).presence.get
    page2 = page1.next

    expect(page1.items[0].client_id).to eq('client1')
    expect(page2.items[0].client_id).to eq('client2')
    expect(page2.has_next?).to be(false)
  end

  # UTS: rest/unit/RSP4/history-pagination-1
  it 'RSP_Pagination_3 - History pagination works the same',
     deviation: 'PaginatedResult#next raises ArgumentError for a Link URL that is not ./-relative' do
    channel_name = "test-RSP-pagination3-#{random_id}"
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1

        if request_count == 1
          req.respond_with(200,
                           [{ 'action' => 2, 'clientId' => 'c1', 'timestamp' => 3000 }],
                           'Link' => "</channels/#{channel_name}/presence/history?page=2>; rel=\"next\"")
        else
          req.respond_with(200, [{ 'action' => 3, 'clientId' => 'c1', 'timestamp' => 1000 }])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    page1 = client.channels.get(channel_name).presence.history
    page2 = page1.next

    expect(page1.items[0].action).to eq(Ably::Models::PresenceMessage::ACTION.Enter)
    expect(page2.items[0].action).to eq(Ably::Models::PresenceMessage::ACTION.Leave)
  end

  # Error Handling

  # UTS: rest/unit/RSP3/get-server-error-3
  it 'RSP_Error_1 - Get with server error throws AblyException' do
    channel_name = "test-RSP-error1-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 500, {
      'error' => {
        'code' => 50000,
        'statusCode' => 500,
        'message' => 'Internal server error'
      }
    })
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    expect { client.channels.get(channel_name).presence.get }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(50000)
      expect(error.status).to eq(500)
    }
  end

  # UTS: rest/unit/RSP4/history-auth-error-2
  it 'RSP_Error_2 - History with invalid auth throws AblyException' do
    channel_name = "test-RSP-error2-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 401, {
      'error' => {
        'code' => 40101,
        'statusCode' => 401,
        'message' => 'Invalid credentials'
      }
    })
    client = rest_client(mock_http, key: 'invalid.key:secret')

    expect { client.channels.get(channel_name).presence.history }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40101)
      expect(error.status).to eq(401)
    }
  end

  # UTS: rest/unit/RSP3/get-channel-not-found-4
  it 'RSP_Error_3 - Get with channel not found' do
    channel_name = "test-RSP-error3-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 404, {
      'error' => {
        'code' => 40400,
        'statusCode' => 404,
        'message' => 'Channel not found'
      }
    })
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    expect { client.channels.get(channel_name).presence.get }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40400)
      expect(error.status).to eq(404)
    }
  end

  # Request Headers

  # UTS: rest/unit/RSP3/get-standard-headers-5
  it 'RSP_Headers_1 - Get includes standard headers' do
    channel_name = "test-RSP-headers1-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.get

    expect(captured_requests[0].headers).to include('X-Ably-Version')
    expect(captured_requests[0].headers['Ably-Agent']).to include('ably-')
    expect(captured_requests[0].headers).to include('Accept')
  end

  # UTS: rest/unit/RSP4/history-auth-header-3
  it 'RSP_Headers_2 - History includes authorization header' do
    channel_name = "test-RSP-headers2-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get(channel_name).presence.history

    expect(captured_requests[0].headers).to include('Authorization')
    expect(captured_requests[0].headers['Authorization']).to start_with('Basic ')
  end

  # UTS: rest/unit/RSP3/get-request-id-enabled-6
  it 'RSP_Headers_3 - Request ID included when enabled' do
    channel_name = "test-RSP-headers3-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', add_request_ids: true)

    client.channels.get(channel_name).presence.get

    expect(captured_requests[0].url.query_params).to include('request_id')
    expect(captured_requests[0].url.query_params['request_id']).not_to be_empty
  end

  # PresenceAction Values

  # UTS: rest/unit/RSP5/presence-action-mapping-8
  it 'RSP_Action_1 - All presence actions correctly mapped' do
    channel_name = "test-RSP-action1-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 200, [
      { 'action' => 0, 'clientId' => 'c1' }, # absent
      { 'action' => 1, 'clientId' => 'c2' }, # present
      { 'action' => 2, 'clientId' => 'c3' }, # enter
      { 'action' => 3, 'clientId' => 'c4' }, # leave
      { 'action' => 4, 'clientId' => 'c5' }  # update
    ])
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.channels.get(channel_name).presence.history

    expect(result.items[0].action).to eq(Ably::Models::PresenceMessage::ACTION.Absent)
    expect(result.items[1].action).to eq(Ably::Models::PresenceMessage::ACTION.Present)
    expect(result.items[2].action).to eq(Ably::Models::PresenceMessage::ACTION.Enter)
    expect(result.items[3].action).to eq(Ably::Models::PresenceMessage::ACTION.Leave)
    expect(result.items[4].action).to eq(Ably::Models::PresenceMessage::ACTION.Update)
  end
end
