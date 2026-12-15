# frozen_string_literal: true

# Derived from uts/rest/unit/request_endpoint.md in ably/specification.
#
# Spec points: RSC25

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/request_endpoint' do
  # The specification's DEFAULT_REST_HOST: the REC1a default primary domain.
  def default_rest_host
    'main.realtime.ably.net'
  end

  # UTS: rest/unit/RSC25/default-primary-domain-0
  it 'RSC25 - default primary domain used for requests' do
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

    expect(captured_requests.length).to eq(1)
    expect(captured_requests[0].url.host).to eq(default_rest_host)
  end

  # UTS: rest/unit/RSC25/custom-endpoint-domain-1
  it 'RSC25 - custom endpoint used for requests' do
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

    expect(captured_requests.length).to eq(1)
    expect(captured_requests[0].url.host).to eq('test.realtime.ably.net')
  end

  # UTS: rest/unit/RSC25/multiple-requests-primary-domain-2
  it 'RSC25 - multiple requests all go to primary domain' do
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
    client.time
    client.time

    expect(captured_requests.length).to eq(3)
    captured_requests.each do |request|
      expect(request.url.host).to eq(default_rest_host)
    end
  end

  # UTS: rest/unit/RSC25/primary-tried-before-fallback-3
  it 'RSC25 - primary domain tried first before fallback' do
    request_count = 0
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        if request_count == 1
          req.respond_with(500, { 'error' => { 'message' => 'Internal error', 'code' => 50000, 'statusCode' => 500 } })
        else
          req.respond_with(200, [1234567890000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.time

    expect(captured_requests.length).to eq(2)
    expect(captured_requests[0].url.host).to eq(default_rest_host)
    expect(captured_requests[1].url.host).not_to eq(default_rest_host)
  end

  # UTS: rest/unit/RSC25/request-path-preserved-4
  it 'RSC25 - request path preserved when sent to primary domain' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.channels.get('test-channel').history

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.url.host).to eq(default_rest_host)
    expect(request.url.path).to eq('/channels/test-channel/messages')
    expect(request.method).to eq('GET')
  end
end
