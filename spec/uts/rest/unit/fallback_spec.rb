# frozen_string_literal: true

# Derived from uts/rest/unit/fallback.md in ably/specification.
#
# Spec points: RSC15, RSC15a, RSC15f, RSC15j, RSC15l, RSC15m, REC1, REC1a, REC1b,
# REC1b1, REC1b2, REC1b3, REC1b4, REC1c, REC1c1, REC1c2, REC1d, REC1d1, REC1d2, REC2,
# REC2a, REC2a1, REC2a2, REC2b, REC2c, REC2c1, REC2c2, REC2c3, REC2c4, REC2c5, REC2c6
#
# fallbackRetryTimeout and httpRequestTimeout are milliseconds in the specification and
# seconds in ably-ruby (fallback_retry_timeout, http_request_timeout).
#
# ably-ruby 2.0 removed the deprecated environment, rest_host, realtime_host and
# fallback_hosts_use_default options. features.md marks every spec point about them
# optional and deprecated, and lets a library without a backwards-compatibility
# requirement omit them, so the tests for those points are not applicable and are
# skipped with not_applicable:.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/fallback' do
  removed_option = 'ably-ruby 2.0 removed this deprecated option, which features.md lets a ' \
                   'library without a backwards-compatibility requirement omit (TO3k2, REC1c, REC1d)'

  def primary_host
    'main.realtime.ably.net'
  end

  def default_fallback_hosts
    %w[
      main.a.fallback.ably-realtime.com
      main.b.fallback.ably-realtime.com
      main.c.fallback.ably-realtime.com
      main.d.fallback.ably-realtime.com
      main.e.fallback.ably-realtime.com
    ]
  end

  # The specification's recurring { "error": { "message": "Internal error", ... } } body.
  def internal_error_body(message = 'Internal error')
    { 'error' => { 'message' => message, 'code' => 50000, 'statusCode' => 500 } }
  end

  # UTS: rest/unit/RSC15m/no-fallback-empty-hosts-0
  it 'RSC15m - fallback only when fallback domains non-empty' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(500, internal_error_body)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', fallback_hosts: [])

    expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.status).to eq(500)
    }
    expect(captured_requests.length).to eq(1)
  end

  # UTS: rest/unit/RSC15a/fallback-random-order-0
  it 'RSC15a - fallback hosts tried in random order' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(500, internal_error_body)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException)

    requests = captured_requests
    expect(requests[0].url.host).to eq(primary_host)

    fallback_hosts_used = requests[1..].map { |r| r.url.host }
    expect(default_fallback_hosts).to include(*fallback_hosts_used)
  end

  # UTS: rest/unit/RSC15l4/cloudfront-error-triggers-fallback-0
  it 'RSC15l4 - CloudFront errors trigger fallback',
     deviation: 'a CloudFront 4xx is not retried against a fallback host' do
    request_count = 0
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        if request_count == 1
          req.respond_with(403,
                           { 'error' => { 'message' => 'Forbidden', 'code' => 40300, 'statusCode' => 403 } },
                           { 'Server' => 'CloudFront' })
        else
          req.respond_with(200, [1234567890000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.time

    expect(captured_requests.length).to eq(2)
    expect(captured_requests[0].url.host).to eq(primary_host)
    expect(captured_requests[1].url.host).not_to eq(primary_host)
  end

  # UTS: rest/unit/RSC15l/connection-refused-fallback-0
  it 'RSC15l - connection refused triggers fallback' do
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: lambda do |conn|
        request_count += 1
        if request_count == 1
          conn.respond_with_refused
        else
          conn.respond_with_success
        end
      end,
      on_request: ->(req) { req.respond_with(200, [1234567890000]) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.time

    expect(result).to be_a(Time)
    expect(request_count).to eq(2)
  end

  # UTS: rest/unit/RSC15l/dns-error-fallback-1
  it 'RSC15l - DNS error triggers fallback' do
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: lambda do |conn|
        request_count += 1
        if request_count == 1
          conn.respond_with_dns_error
        else
          conn.respond_with_success
        end
      end,
      on_request: ->(req) { req.respond_with(200, [1234567890000]) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.time

    expect(result).to be_a(Time)
    expect(request_count).to eq(2)
  end

  # UTS: rest/unit/RSC15l/connection-timeout-fallback-2
  it 'RSC15l - connection timeout triggers fallback' do
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: lambda do |conn|
        request_count += 1
        if request_count == 1
          conn.respond_with_timeout
        else
          conn.respond_with_success
        end
      end,
      on_request: ->(req) { req.respond_with(200, [1234567890000]) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', http_request_timeout: 1)

    result = client.time

    expect(result).to be_a(Time)
    expect(request_count).to eq(2)
  end

  # UTS: rest/unit/RSC15l/request-timeout-fallback-3
  it 'RSC15l - request timeout triggers fallback' do
    request_count = 0
    captured_hosts = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: lambda do |conn|
        captured_hosts << conn.host
        conn.respond_with_success
      end,
      on_request: lambda do |req|
        request_count += 1
        if request_count == 1
          req.respond_with_timeout
        else
          req.respond_with(200, [1234567890000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', http_request_timeout: 1)

    result = client.time

    expect(result).to be_a(Time)
    expect(request_count).to eq(2)
    expect(captured_hosts[0]).not_to eq(captured_hosts[1])
  end

  # UTS: rest/unit/RSC15l/http-5xx-triggers-fallback-4
  it 'RSC15l - HTTP 5xx errors trigger fallback' do
    [500, 501, 502, 503, 504].each do |status_code|
      request_count = 0

      mock_http = UTS::MockHttpClient.new(
        on_connection_attempt: ->(conn) { conn.respond_with_success },
        on_request: lambda do |req|
          request_count += 1
          if request_count == 1
            req.respond_with(status_code,
                             { 'error' => { 'message' => 'Error', 'code' => status_code * 100, 'statusCode' => status_code } })
          else
            req.respond_with(200, [1234567890000])
          end
        end
      )
      client = rest_client(mock_http, key: 'appId.keyId:keySecret')

      result = client.time

      expect(result).to be_a(Time)
      expect(request_count).to eq(2), "status #{status_code}"
    end
  end

  # UTS: rest/unit/RSC15l/http-4xx-no-fallback-5
  it 'RSC15l - HTTP 4xx errors do NOT trigger fallback' do
    [400, 401, 404].each do |status_code|
      request_count = 0

      mock_http = UTS::MockHttpClient.new(
        on_connection_attempt: ->(conn) { conn.respond_with_success },
        on_request: lambda do |req|
          request_count += 1
          req.respond_with(status_code,
                           { 'error' => { 'message' => 'Error', 'code' => status_code * 100, 'statusCode' => status_code } })
        end
      )
      client = rest_client(mock_http, key: 'appId.keyId:keySecret')

      expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
        expect(error.status).to eq(status_code)
      }
      expect(request_count).to eq(1), "status #{status_code}"
    end
  end

  # UTS: rest/unit/RSC15j/host-header-matches-request-0
  it 'RSC15j - Host header matches request host' do
    request_count = 0
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        if request_count == 1
          req.respond_with(500, internal_error_body)
        else
          req.respond_with(200, [1234567890000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.time

    request_1 = captured_requests[0]
    request_2 = captured_requests[1]

    # DEVIATION: see deviations.md (Mock Infrastructure Limitations). The Host header is
    # written by the transport from the request URL, below the Faraday adapter the mock
    # replaces, so the mock never sees one. What is observable: the library sets no Host
    # header of its own that could disagree with the URL, and the two requests went to
    # different hosts. Spec: request_N.headers["Host"] == request_N.url.host, and the two
    # Host headers differ.
    expect(request_1.headers).not_to include('Host')
    expect(request_2.headers).not_to include('Host')
    expect(request_1.url.host).not_to eq(request_2.url.host)
  end

  # UTS: rest/unit/RSC15f/successful-fallback-cached-0
  it 'RSC15f - successful fallback host cached' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.host == primary_host
          req.respond_with(500, internal_error_body)
        else
          req.respond_with(200, [1000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', fallback_retry_timeout: 60)

    client.time
    client.time

    expect(captured_requests.length).to eq(3)
    expect(captured_requests[0].url.host).to eq(primary_host)
    expect(captured_requests[1].url.host).not_to eq(primary_host)

    fallback_host = captured_requests[1].url.host

    expect(captured_requests[2].url.host).to eq(fallback_host)
  end

  # UTS: rest/unit/RSC15f/cached-fallback-expires-1
  it 'RSC15f - cached fallback expires after timeout' do
    enable_fake_timers
    captured_requests = []
    primary_request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.host == primary_host
          primary_request_count += 1
          if primary_request_count == 1
            req.respond_with(500, internal_error_body)
          else
            req.respond_with(200, [2000])
          end
        else
          req.respond_with(200, [1000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', fallback_retry_timeout: 0.1)

    client.time

    advance_time(150)

    client.time

    expect(captured_requests.length).to eq(3)
    expect(captured_requests[2].url.host).to eq(primary_host)
  end

  # UTS: rest/unit/RSC15f/expired-not-resurrected-2
  it 'RSC15f - expired preferred fallback host not resurrected by late in-flight success' do
    enable_fake_timers

    held_request = nil
    request_index = 0
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_index += 1
        if request_index == 1
          req.respond_with(500, { 'error' => { 'message' => 'fail', 'code' => 50000, 'statusCode' => 500 } })
        elsif request_index == 2
          req.respond_with(200, [1000])
        elsif request_index == 3
          # Held: left unanswered, so the mock queues it for await_request.
          held_request = req
        else
          req.respond_with(200, [1000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', fallback_retry_timeout: 0.1)

    # Requests 1 and 2: primary fails, fallback succeeds and is cached
    client.time

    # Request 3: goes to the cached fallback and is held
    request_future = in_background { client.time }
    # Wait for request 3 to reach the mock before moving on, so request 4 cannot overtake it.
    expect(mock_http.await_request).to be(held_request)

    advance_time(150)

    # Request 4: the cache has expired, so the primary is tried again
    client.time

    # Let the held request 3 complete successfully
    held_request.respond_with(200, [1000])
    request_future.value

    # Request 5: the late success must not have re-pinned the fallback
    client.time

    expect(captured_requests.length).to eq(5)
    expect(captured_requests[0].url.host).to eq(primary_host)
    expect(captured_requests[1].url.host).not_to eq(primary_host)

    fallback_host = captured_requests[1].url.host

    expect(captured_requests[2].url.host).to eq(fallback_host)
    expect(captured_requests[3].url.host).to eq(primary_host)
    expect(captured_requests[4].url.host).to eq(primary_host)
  end

  # UTS: rest/unit/REC1a/default-primary-domain-0
  it 'REC1a - default primary domain' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1234567890000])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.time

    expect(captured_requests[0].url.host).to eq('main.realtime.ably.net')
  end

  # UTS: rest/unit/REC1b2/explicit-hostname-with-period-0
  it 'REC1b2 - endpoint option as explicit hostname (with period)' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1234567890000])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', endpoint: 'custom.ably.example.com')

    client.time

    expect(captured_requests[0].url.host).to eq('custom.ably.example.com')
  end

  # UTS: rest/unit/REC1b2/endpoint-localhost-1
  it 'REC1b2 - endpoint option as localhost' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1234567890000])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', endpoint: 'localhost')

    client.time

    expect(captured_requests[0].url.host).to eq('localhost')
  end

  # UTS: rest/unit/REC1b2/endpoint-ipv6-address-2
  it 'REC1b2 - endpoint option as IPv6 address' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1234567890000])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', endpoint: '::1')

    client.time

    # IPv6 addresses may be bracketed in URLs
    expect(captured_requests[0].url.host).to eq('::1').or eq('[::1]')
  end

  # UTS: rest/unit/REC1b3/nonprod-routing-policy-0
  it 'REC1b3 - endpoint option as nonprod routing policy' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1234567890000])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', endpoint: 'nonprod:staging')

    client.time

    expect(captured_requests[0].url.host).to eq('staging.realtime.ably-nonprod.net')
  end

  # UTS: rest/unit/REC1b4/production-routing-policy-0
  it 'REC1b4 - endpoint option as production routing policy' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1234567890000])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', endpoint: 'test')

    client.time

    expect(captured_requests[0].url.host).to eq('test.realtime.ably.net')
  end

  # UTS: rest/unit/REC1b1/endpoint-conflicts-environment-0
  it 'REC1b1 - endpoint conflicts with deprecated environment option',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC1b1/endpoint-conflicts-resthost-1
  it 'REC1b1 - endpoint conflicts with deprecated restHost option',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC1b1/endpoint-conflicts-realtimehost-2
  it 'REC1b1 - endpoint conflicts with deprecated realtimeHost option',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC1b1/endpoint-conflicts-fallback-default-3
  it 'REC1b1 - endpoint conflicts with deprecated fallbackHostsUseDefault option',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC1c2/environment-sets-primary-domain-0
  it 'REC1c2 - deprecated environment option determines primary domain',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC1c1/environment-conflicts-resthost-0
  it 'REC1c1 - environment conflicts with restHost',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC1c1/environment-conflicts-realtimehost-1
  it 'REC1c1 - environment conflicts with realtimeHost',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC1d1/resthost-sets-primary-domain-0
  it 'REC1d1 - deprecated restHost option determines primary domain',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC1d2/realtimehost-sets-primary-domain-0
  it 'REC1d2 - deprecated realtimeHost option determines primary domain (when restHost not set)',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC1d/resthost-precedence-over-realtimehost-0
  it 'REC1d - restHost takes precedence over realtimeHost',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC2c1/default-fallback-domains-0
  it 'REC2c1 - default fallback domains' do
    request_count = 0
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        if request_count == 1
          req.respond_with(500, internal_error_body)
        else
          req.respond_with(200, [1234567890000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.time

    expect(captured_requests.length).to eq(2)
    expect(captured_requests[0].url.host).to eq('main.realtime.ably.net')
    expect(default_fallback_hosts).to include(captured_requests[1].url.host)
  end

  # UTS: rest/unit/REC2a2/custom-fallback-hosts-0
  it 'REC2a2 - custom fallbackHosts option' do
    request_count = 0
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        if request_count == 1
          req.respond_with(500, internal_error_body)
        else
          req.respond_with(200, [1234567890000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret',
                                    fallback_hosts: ['fb1.example.com', 'fb2.example.com', 'fb3.example.com'])

    client.time

    expect(captured_requests.length).to eq(2)
    expect(captured_requests[0].url.host).to eq('main.realtime.ably.net')
    expect(['fb1.example.com', 'fb2.example.com', 'fb3.example.com']).to include(captured_requests[1].url.host)
  end

  # UTS: rest/unit/REC2a1/fallback-hosts-conflicts-use-default-0
  it 'REC2a1 - fallbackHosts conflicts with fallbackHostsUseDefault',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC2b/fallback-hosts-use-default-0
  it 'REC2b - deprecated fallbackHostsUseDefault option',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC2c2/explicit-hostname-no-fallbacks-0
  it 'REC2c2 - explicit hostname endpoint has no fallbacks' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(500, internal_error_body)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', endpoint: 'custom.ably.example.com')

    expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException)

    expect(captured_requests.length).to eq(1)
    expect(captured_requests[0].url.host).to eq('custom.ably.example.com')
  end

  # UTS: rest/unit/REC2c3/nonprod-fallback-domains-0
  it 'REC2c3 - nonprod routing policy fallback domains' do
    request_count = 0
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        if request_count == 1
          req.respond_with(500, internal_error_body)
        else
          req.respond_with(200, [1234567890000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', endpoint: 'nonprod:staging')

    client.time

    expect(captured_requests.length).to eq(2)
    expect(captured_requests[0].url.host).to eq('staging.realtime.ably-nonprod.net')

    expected_fallbacks = %w[a b c d e].map { |id| "staging.#{id}.fallback.ably-realtime-nonprod.com" }
    expect(expected_fallbacks).to include(captured_requests[1].url.host)
  end

  # UTS: rest/unit/REC2c4/production-endpoint-fallback-domains-0
  it 'REC2c4 - production routing policy fallback domains (via endpoint)' do
    request_count = 0
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        if request_count == 1
          req.respond_with(500, internal_error_body)
        else
          req.respond_with(200, [1234567890000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', endpoint: 'test')

    client.time

    expect(captured_requests.length).to eq(2)
    expect(captured_requests[0].url.host).to eq('test.realtime.ably.net')

    expected_fallbacks = %w[a b c d e].map { |id| "test.#{id}.fallback.ably-realtime.com" }
    expect(expected_fallbacks).to include(captured_requests[1].url.host)
  end

  # UTS: rest/unit/REC2c5/production-environment-fallback-domains-0
  it 'REC2c5 - production routing policy fallback domains (via deprecated environment)',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC2c6/custom-resthost-no-fallbacks-0
  it 'REC2c6 - custom restHost has no fallbacks',
     not_applicable: removed_option do
  end

  # UTS: rest/unit/REC2c6/custom-realtimehost-no-fallbacks-1
  it 'REC2c6 - custom realtimeHost has no fallbacks',
     not_applicable: removed_option do
  end
end
