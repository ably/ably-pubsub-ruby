# frozen_string_literal: true

# Derived from uts/rest/unit/channel/history.md in ably/specification.
#
# Spec points: RSL2, RSL2a, RSL2b, RSL2b1, RSL2b2, RSL2b3

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/channel/history' do
  # UTS: rest/unit/RSL2a/returns-paginated-result-0
  it 'RSL2a - history returns PaginatedResult' do
    channel_name = "test-RSL2a-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          { 'id' => 'msg1', 'name' => 'event1', 'data' => 'data1', 'timestamp' => 1000 },
          { 'id' => 'msg2', 'name' => 'event2', 'data' => 'data2', 'timestamp' => 2000 }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    result = channel.history

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items).to be_a(Array)
    expect(result.items.length).to eq(2)

    expect(result.items[0]).to be_a(Ably::Models::Message)
    expect(result.items[0].id).to eq('msg1')
    expect(result.items[0].name).to eq('event1')
    expect(result.items[0].data).to eq('data1')
  end

  # UTS: rest/unit/RSL2b/query-parameters-0
  it 'RSL2b - history query parameters' do
    channel_name = "test-RSL2b-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    test_cases = [
      { parameter: 'start', value: 1234567890000 },
      { parameter: 'end', value: 1234567899999 },
      { parameter: 'direction', value: 'backwards' },
      { parameter: 'direction', value: 'forwards' },
      { parameter: 'limit', value: 50 }
    ]

    test_cases.each do |test_case|
      captured_requests.clear

      params = {}
      params[test_case[:parameter].to_sym] = test_case[:value]

      channel.history(params)

      request = captured_requests[0]
      expect(request.url.query_params[test_case[:parameter]]).to eq(test_case[:value].to_s)
    end
  end

  # UTS: rest/unit/RSL2b1/default-direction-backwards-0
  it 'RSL2b1 - default direction is backwards' do
    channel_name = "test-RSL2b1-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    channel.history # No direction specified

    request = captured_requests[0]

    # Either direction param is absent (server default) or explicitly "backwards"
    if request.url.query_params.key?('direction')
      expect(request.url.query_params['direction']).to eq('backwards')
    end
    # If absent, server defaults to backwards per spec
  end

  # UTS: rest/unit/RSL2b2/limit-parameter-0
  it 'RSL2b2 - limit parameter' do
    channel_name = "test-RSL2b2-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          { 'id' => 'msg1', 'name' => 'e', 'data' => 'd', 'timestamp' => 1000 },
          { 'id' => 'msg2', 'name' => 'e', 'data' => 'd', 'timestamp' => 2000 },
          { 'id' => 'msg3', 'name' => 'e', 'data' => 'd', 'timestamp' => 3000 }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    channel.history(limit: 10)

    request = captured_requests[0]
    expect(request.url.query_params['limit']).to eq('10')
  end

  # UTS: rest/unit/RSL2b3/default-limit-hundred-0
  it 'RSL2b3 - default limit is 100' do
    channel_name = "test-RSL2b3-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    channel.history # No limit specified

    request = captured_requests[0]

    # Either limit param is absent (server default) or explicitly "100"
    if request.url.query_params.key?('limit')
      expect(request.url.query_params['limit']).to eq('100')
    end
    # If absent, server defaults to 100 per spec
  end

  # UTS: rest/unit/RSL2/request-url-format-0
  it 'RSL2 - history request URL format',
     deviation: 'channel names are form-encoded in the path, so a space becomes "+" rather than "%20"' do
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    test_cases = [
      "test-RSL2-simple-#{random_id}",
      "test-RSL2-with:colon-#{random_id}",
      "test-RSL2-with/slash-#{random_id}",
      "test-RSL2-with space-#{random_id}"
    ]

    test_cases.each do |channel_name|
      captured_requests.clear
      request_count = 0

      channel = client.channels.get(channel_name)
      channel.history

      expect(request_count).to eq(1)
      request = captured_requests[0]
      expect(request.method).to eq('GET')
      expect(request.url.path).to eq("/channels/#{encode_uri_component(channel_name)}/messages")
    end
  end

  # UTS: rest/unit/RSL2/history-time-range-1
  it 'RSL2 - history with time range' do
    channel_name = "test-RSL2-timerange-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          { 'id' => 'msg1', 'name' => 'e', 'data' => 'd', 'timestamp' => 1500 }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    channel.history(start: 1000, end: 2000)

    request = captured_requests[0]
    expect(request.url.query_params['start']).to eq('1000')
    expect(request.url.query_params['end']).to eq('2000')
  end
end
