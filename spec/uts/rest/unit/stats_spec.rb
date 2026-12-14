# frozen_string_literal: true

# Derived from uts/rest/unit/stats.md in ably/specification.
#
# Spec points: RSC6, RSC6a, RSC6b1, RSC6b2, RSC6b3, RSC6b4

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/stats' do
  # The specification's MockHttpClient whose onRequest appends each request to
  # +captured_requests+ and answers it with an empty page.
  def capturing_mock(captured_requests)
    UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
  end

  def millis_since_epoch(time)
    (time.to_f * 1000).round
  end

  # UTS: rest/unit/RSC6a/returns-paginated-stats-0
  it 'RSC6a - stats() returns PaginatedResult with Stats objects' do
    captured_requests = []
    stats_data = [
      {
        'intervalId' => '2024-01-01:00:00',
        'unit' => 'hour',
        'all' => {
          'messages' => { 'count' => 100, 'data' => 5000 },
          'all' => { 'count' => 100, 'data' => 5000 }
        }
      },
      {
        'intervalId' => '2024-01-01:01:00',
        'unit' => 'hour',
        'all' => {
          'messages' => { 'count' => 150, 'data' => 7500 },
          'all' => { 'count' => 150, 'data' => 7500 }
        }
      }
    ]

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, stats_data)
      end
    )
    client = rest_client(mock_http, key: 'app.key:secret')

    result = client.stats

    # Result should be a PaginatedResult
    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to eq(2)
    expect(result.items).to all(be_a(Ably::Models::Stats))

    # Stats objects should have correct fields
    expect(result.items[0].interval_id).to eq('2024-01-01:00:00')
    expect(result.items[0].unit).to eq('hour')
    expect(result.items[1].interval_id).to eq('2024-01-01:01:00')

    # Verify correct endpoint and method
    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.path).to eq('/stats')
  end

  # UTS: rest/unit/RSC6a/authenticated-with-headers-1
  it 'RSC6a - stats() sends authenticated request with standard headers' do
    captured_requests = []
    mock_http = capturing_mock(captured_requests)
    client = rest_client(mock_http, key: 'app.key:secret')

    client.stats

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]

    # Request must be authenticated
    expect(request.headers).to include('Authorization')

    # Standard Ably headers must be present
    expect(request.headers).to include('X-Ably-Version')
    expect(request.headers).to include('Ably-Agent')
  end

  # UTS: rest/unit/RSC6b1/start-param-millis-0
  it 'RSC6b1 - stats() with start parameter' do
    captured_requests = []
    mock_http = capturing_mock(captured_requests)
    client = rest_client(mock_http, key: 'app.key:secret')

    start_time = Time.utc(2024, 1, 1, 0, 0, 0)
    client.stats(start: start_time)

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.url.query_params['start']).to eq(millis_since_epoch(start_time).to_s)
  end

  # UTS: rest/unit/RSC6b1/end-param-millis-1
  it 'RSC6b1 - stats() with end parameter' do
    captured_requests = []
    mock_http = capturing_mock(captured_requests)
    client = rest_client(mock_http, key: 'app.key:secret')

    end_time = Time.utc(2024, 1, 31, 23, 59, 59)
    client.stats(end: end_time)

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.url.query_params['end']).to eq(millis_since_epoch(end_time).to_s)
  end

  # UTS: rest/unit/RSC6b1/start-and-end-params-2
  it 'RSC6b1 - stats() with start and end parameters' do
    captured_requests = []
    mock_http = capturing_mock(captured_requests)
    client = rest_client(mock_http, key: 'app.key:secret')

    start_time = Time.utc(2024, 1, 1, 0, 0, 0)
    end_time = Time.utc(2024, 1, 31, 23, 59, 59)
    client.stats(start: start_time, end: end_time)

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.url.query_params['start']).to eq(millis_since_epoch(start_time).to_s)
    expect(request.url.query_params['end']).to eq(millis_since_epoch(end_time).to_s)
  end

  # UTS: rest/unit/RSC6b2/direction-param-forwards-0
  it 'RSC6b2 - stats() with direction parameter' do
    captured_requests = []
    mock_http = capturing_mock(captured_requests)
    client = rest_client(mock_http, key: 'app.key:secret')

    client.stats(direction: 'forwards')

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.url.query_params['direction']).to eq('forwards')
  end

  # UTS: rest/unit/RSC6b2/direction-defaults-backwards-1
  it 'RSC6b2 - stats() direction defaults to backwards' do
    captured_requests = []
    mock_http = capturing_mock(captured_requests)
    client = rest_client(mock_http, key: 'app.key:secret')

    client.stats

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]

    # The specification accepts either an absent direction (server default) or "backwards".
    # ably-ruby sends "backwards".
    expect(request.url.query_params['direction']).to eq('backwards')
  end

  # UTS: rest/unit/RSC6b3/limit-param-value-0
  it 'RSC6b3 - stats() with limit parameter' do
    captured_requests = []
    mock_http = capturing_mock(captured_requests)
    client = rest_client(mock_http, key: 'app.key:secret')

    client.stats(limit: 10)

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.url.query_params['limit']).to eq('10')
  end

  # UTS: rest/unit/RSC6b3/limit-defaults-to-100-1
  it 'RSC6b3 - stats() limit defaults to 100' do
    captured_requests = []
    mock_http = capturing_mock(captured_requests)
    client = rest_client(mock_http, key: 'app.key:secret')

    client.stats

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]

    # The specification accepts either an absent limit (server default) or "100". ably-ruby
    # sends "100".
    expect(request.url.query_params['limit']).to eq('100')
  end

  # UTS: rest/unit/RSC6b4/unit-param-values-0
  it 'RSC6b4 - stats() with unit parameter' do
    captured_requests = []
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'app.key:secret')

    test_cases = %w[minute hour day month]

    test_cases.each do |unit|
      captured_requests = []

      client.stats(unit: unit)

      expect(captured_requests.length).to eq(1)
      request = captured_requests[0]
      expect(request.url.query_params['unit']).to eq(unit)
    end
  end

  # UTS: rest/unit/RSC6b4/unit-defaults-to-minute-1
  it 'RSC6b4 - stats() unit defaults to minute' do
    captured_requests = []
    mock_http = capturing_mock(captured_requests)
    client = rest_client(mock_http, key: 'app.key:secret')

    client.stats

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]

    # The specification accepts either an absent unit (server default) or "minute". ably-ruby
    # sends "minute".
    expect(request.url.query_params['unit']).to eq('minute')
  end

  # UTS: rest/unit/RSC6b/all-params-combined-0
  it 'RSC6b - stats() with all parameters combined' do
    captured_requests = []
    mock_http = capturing_mock(captured_requests)
    client = rest_client(mock_http, key: 'app.key:secret')

    start_time = Time.utc(2024, 1, 1, 0, 0, 0)
    end_time = Time.utc(2024, 1, 31, 23, 59, 59)
    client.stats(
      start: start_time,
      end: end_time,
      direction: 'forwards',
      limit: 50,
      unit: 'hour'
    )

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.url.query_params['start']).to eq(millis_since_epoch(start_time).to_s)
    expect(request.url.query_params['end']).to eq(millis_since_epoch(end_time).to_s)
    expect(request.url.query_params['direction']).to eq('forwards')
    expect(request.url.query_params['limit']).to eq('50')
    expect(request.url.query_params['unit']).to eq('hour')
  end

  # UTS: rest/unit/RSC6a/no-params-clean-request-2
  it 'RSC6a - stats() with no parameters sends no query params' do
    captured_requests = []
    mock_http = capturing_mock(captured_requests)
    client = rest_client(mock_http, key: 'app.key:secret')

    client.stats

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.path).to eq('/stats')

    # DEVIATION: the specification expects no query parameters, leaving the server to apply
    # its defaults. ably-ruby sends the REST API defaults explicitly (Client#stats), which
    # RSC6b2-4 permit; see spec/uts/deviations.md.
    expect(request.url.query_params).to eq('direction' => 'backwards', 'unit' => 'minute', 'limit' => '100')
  end

  # UTS: rest/unit/RSC6a/pagination-link-headers-3
  it 'RSC6a - stats() pagination with Link headers',
     deviation: 'PaginatedResult#next raises ArgumentError for a Link URL that is not ./-relative' do
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        request_count += 1
        if request_count == 1
          req.respond_with(200,
                           [{ 'intervalId' => '2024-01-01:01:00', 'unit' => 'hour' }],
                           'Link' => '</stats?start=1704070800000&limit=1>; rel="next"')
        else
          req.respond_with(200,
                           [{ 'intervalId' => '2024-01-01:00:00', 'unit' => 'hour' }])
        end
      end
    )
    client = rest_client(mock_http, key: 'app.key:secret')

    page1 = client.stats(limit: 1)
    page2 = page1.next

    # First page
    expect(page1.items.length).to eq(1)
    expect(page1.items[0].interval_id).to eq('2024-01-01:01:00')
    expect(page1.has_next?).to be(true)
    expect(page1.last?).to be(false)

    # Second page
    expect(page2.items.length).to eq(1)
    expect(page2.items[0].interval_id).to eq('2024-01-01:00:00')
    expect(page2.has_next?).to be(false)
    expect(page2.last?).to be(true)
  end

  # UTS: rest/unit/RSC6a/empty-results-handled-4
  it 'RSC6a - stats() empty results' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, []) }
    )
    client = rest_client(mock_http, key: 'app.key:secret')

    result = client.stats

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to eq(0)
    expect(result.has_next?).to be(false)
    expect(result.last?).to be(true)
  end

  # UTS: rest/unit/RSC6a/error-propagated-5
  it 'RSC6a - stats() error handling' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(401, {
          'error' => {
            'message' => 'Unauthorized',
            'code' => 40100,
            'statusCode' => 401
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'app.key:secret')

    expect { client.stats }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.status).to eq(401)
      expect(error.code).to eq(40100)
    }
  end
end
