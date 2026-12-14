# frozen_string_literal: true

# Derived from uts/rest/unit/channel/publish.md in ably/specification.
#
# Spec points: RSL1, RSL1a, RSL1b, RSL1c, RSL1d, RSL1e, RSL1h, RSL1i, RSL1j, RSL1l, RSL1m

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/channel/publish' do
  # UTS: rest/unit/RSL1a/publish-name-and-data-0
  it 'RSL1a, RSL1b - publish with name and data',
     deviation: 'publish POSTs to /channels/<name>/publish rather than /channels/<name>/messages' do
    channel_name = "test-RSL1a-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['serial1'] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.publish('greeting', 'hello')

    request = captured_requests[0]

    # RSL1b - single message published
    expect(request.method).to eq('POST')
    expect(request.url.path).to eq('/channels/' + encode_uri_component(channel_name) + '/messages')

    # NOTE: the specification allows a single message to be sent as an object or as an
    # array of one; published_messages reads either as an array.
    body = published_messages(request)
    expect(body).to be_a(Array)
    expect(body.length).to eq(1)
    expect(body[0]['name']).to eq('greeting')
    expect(body[0]['data']).to eq('hello')
  end

  # UTS: rest/unit/RSL1a/publish-message-array-1
  it 'RSL1a, RSL1c - publish with Message array' do
    channel_name = "test-RSL1c-#{random_id}"
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        req.respond_with(201, { 'serials' => %w[s1 s2 s3] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    messages = [
      Ably::Models::Message.new(name: 'event1', data: 'data1'),
      Ably::Models::Message.new(name: 'event2', data: { 'key' => 'value' }),
      Ably::Models::Message.new(name: 'event3', data: "\x01\x02\x03".b)
    ]
    channel.publish(messages)

    # RSL1c - single request for array
    expect(request_count).to eq(1)

    request = captured_requests[0]
    body = JSON.parse(request.body)

    expect(body.length).to eq(3)
    expect(body[0]['name']).to eq('event1')
    expect(body[0]['data']).to eq('data1')
    expect(body[1]['name']).to eq('event2')
    expect(body[1]['data']).to be_a(String)
    expect(JSON.parse(body[1]['data'])).to eq({ 'key' => 'value' })
    expect(body[1]['encoding']).to eq('json')
    # Note: binary data encoding tested separately in encoding tests
  end

  # UTS: rest/unit/RSL1e/null-name-and-data-0
  it 'RSL1e - null name and data' do
    channel_name = "test-RSL1e-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    test_cases = [
      { name: nil, data: 'hello' },
      { name: 'event', data: nil },
      { name: nil, data: nil }
    ]

    test_cases.each do |test_case|
      captured_requests.clear

      channel.publish(test_case[:name], test_case[:data])

      body = published_messages(captured_requests[0])
      expect(body.length).to eq(1)
      expect(body[0]['name']).to eq(test_case[:name]) unless test_case[:name].nil?
      expect(body[0]['data']).to eq(test_case[:data]) unless test_case[:data].nil?
      expect(body[0]).not_to include('name') if test_case[:name].nil?
      expect(body[0]).not_to include('data') if test_case[:data].nil?
    end
  end

  # UTS: rest/unit/RSL1h/publish-signature-0
  it 'RSL1h - publish(name, data) signature' do
    channel_name = "test-RSL1h-#{random_id}"
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    # Ruby has no compile-time check of the argument count. RSL1h lets a library keep the
    # attributes argument it supported in 1.x, which ably-ruby does.
    channel.publish('event', 'payload')

    expect(request_count).to eq(1)
    body = published_messages(captured_requests[0])
    expect(body[0]['name']).to eq('event')
    expect(body[0]['data']).to eq('payload')
  end

  # UTS: rest/unit/RSL1i/message-size-limit-0
  it 'RSL1i - message size limit',
     spec_error: 'RSL1i fixture: the 1024-byte case is 1029 bytes once the name counts (TM6a)',
     deviation: 'MaxMessageSizeExceeded carries no error code, where RSL1i requires 40009' do
    channel_name = "test-RSL1i-#{random_id}"
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', max_message_size: 1024)
    channel = client.channels.get(channel_name)

    test_cases = [
      { size: 1000, expected: 'Success' },
      { size: 1024, expected: 'Success' },
      { size: 1025, expected: 'Error' },
      { size: 10000, expected: 'Error' }
    ]

    test_cases.each do |test_case|
      captured_requests.clear
      request_count = 0

      large_data = 'x' * test_case[:size]

      if test_case[:expected] == 'Success'
        channel.publish('event', large_data)
        expect(request_count).to eq(1)
      else
        expect { channel.publish('event', large_data) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
          expect(error.code).to eq(40009)
        }
        expect(request_count).to eq(0) # Request never sent
      end
    end
  end

  # UTS: rest/unit/RSL1j/all-attributes-transmitted-0
  it 'RSL1j - all Message attributes transmitted' do
    channel_name = "test-RSL1j-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    message = Ably::Models::Message.new(
      name: 'test-event',
      data: 'test-data',
      client_id: 'explicit-client-id', # RSL1m tests cover whether this should be sent
      id: 'custom-message-id',
      extras: { 'push' => { 'notification' => { 'title' => 'Test' } } }
    )

    channel.publish(message)

    body = published_messages(captured_requests[0])[0]

    expect(body['name']).to eq('test-event')
    expect(body['data']).to eq('test-data')
    expect(body['id']).to eq('custom-message-id')
    expect(body['extras']['push']['notification']['title']).to eq('Test')
    # clientId handling is tested separately in RSL1m tests
  end

  # UTS: rest/unit/RSL1l/params-as-querystring-0
  it 'RSL1l - publish params as querystring' do
    channel_name = "test-RSL1l-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    params = {
      'customParam' => 'customValue',
      'anotherParam' => '123'
    }

    channel.publish(Ably::Models::Message.new(name: 'event', data: 'data'), params)

    request = captured_requests[0]

    expect(request.url.query_params['customParam']).to eq('customValue')
    expect(request.url.query_params['anotherParam']).to eq('123')
  end

  # UTS: rest/unit/RSL1m/clientid-not-injected-0
  it 'RSL1m - clientId not set from library clientId' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
    rest_client(mock_http, key: 'appId.keyId:keySecret', client_id: 'library-client-id')

    channel_name_m1 = "test-RSL1m1-#{random_id}"
    channel_name_m2 = "test-RSL1m2-#{random_id}"
    channel_name_m3 = "test-RSL1m3-#{random_id}"

    # RSL1m1 - Message with no clientId
    captured_requests.clear

    client_with_id = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      use_binary_protocol: false,
      client_id: 'lib-client'
    )
    client_with_id.channels.get(channel_name_m1).publish('e', 'd')

    body = published_messages(captured_requests[0])[0]
    expect(body).not_to include('clientId') # Library should not inject its clientId

    # RSL1m2 - Message clientId matches library
    captured_requests.clear

    client_with_id.channels.get(channel_name_m2).publish(
      Ably::Models::Message.new(name: 'e', data: 'd', client_id: 'lib-client')
    )

    body = published_messages(captured_requests[0])[0]
    expect(body['clientId']).to eq('lib-client') # Explicit clientId preserved

    # RSL1m3 - Unidentified client with message clientId
    captured_requests.clear

    client_no_id = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    client_no_id.channels.get(channel_name_m3).publish(
      Ably::Models::Message.new(name: 'e', data: 'd', client_id: 'msg-client')
    )

    body = published_messages(captured_requests[0])[0]
    expect(body['clientId']).to eq('msg-client')
  end
end
