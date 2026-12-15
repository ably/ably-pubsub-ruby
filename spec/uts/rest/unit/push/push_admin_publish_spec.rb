# frozen_string_literal: true

# Derived from uts/rest/unit/push/push_admin_publish.md in ably/specification.
#
# Spec points: RSH1, RSH1a

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/push/push_admin_publish' do
  # UTS: rest/unit/RSH1/push-admin-accessible-0
  it 'RSH1 - client.push.admin exposes PushAdmin object' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, {}) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    expect(client.push).to be_a(Ably::PubSub::Http::Push)
    expect(client.push.admin).to be_a(Ably::PubSub::Http::Push::Admin)
    expect(client.push.admin.device_registrations).to be_a(Ably::PubSub::Http::Push::DeviceRegistrations)
    expect(client.push.admin.channel_subscriptions).to be_a(Ably::PubSub::Http::Push::ChannelSubscriptions)
  end

  # UTS: rest/unit/RSH1a/publish-post-push-publish-0
  it 'RSH1a - publish sends POST to /push/publish' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {})
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    client.push.admin.publish(
      { 'transportType' => 'apns', 'deviceToken' => 'foo' },
      { 'notification' => { 'title' => 'Test', 'body' => 'Hello' } }
    )

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('POST')
    expect(request.url.path).to eq('/push/publish')

    body = JSON.parse(request.body)
    expect(body['recipient']['transportType']).to eq('apns')
    expect(body['recipient']['deviceToken']).to eq('foo')
    expect(body['notification']['title']).to eq('Test')
    expect(body['notification']['body']).to eq('Hello')
  end

  # UTS: rest/unit/RSH1a/publish-clientid-recipient-1
  it 'RSH1a - publish with clientId recipient' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {})
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    client.push.admin.publish(
      { 'clientId' => 'user-123' },
      { 'data' => { 'key' => 'value' } }
    )

    expect(captured_requests.length).to eq(1)

    body = JSON.parse(captured_requests[0].body)
    expect(body['recipient']['clientId']).to eq('user-123')
    expect(body['data']['key']).to eq('value')
  end

  # UTS: rest/unit/RSH1a/publish-deviceid-recipient-2
  it 'RSH1a - publish with deviceId recipient' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {})
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    client.push.admin.publish(
      { 'deviceId' => 'device-abc' },
      { 'notification' => { 'title' => 'Device Push' } }
    )

    expect(captured_requests.length).to eq(1)

    body = JSON.parse(captured_requests[0].body)
    expect(body['recipient']['deviceId']).to eq('device-abc')
    expect(body['notification']['title']).to eq('Device Push')
  end

  # UTS: rest/unit/RSH1a/rejects-empty-recipient-3
  it 'RSH1a - publish rejects empty recipient' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {})
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # DEVIATION: the spec expects an Ably error with code 40000. Admin#publish rejects an
    # empty recipient locally with a plain ArgumentError, which has no code.
    expect {
      client.push.admin.publish({}, { 'notification' => { 'title' => 'Test' } })
    }.to raise_error(ArgumentError, /recipient/i)

    # No HTTP request should have been made
    expect(captured_requests.length).to eq(0)
  end

  # UTS: rest/unit/RSH1a/rejects-empty-data-4
  it 'RSH1a - publish rejects empty data' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {})
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # DEVIATION: the spec expects an Ably error with code 40000. Admin#publish rejects
    # empty data locally with a plain ArgumentError, which has no code.
    expect {
      client.push.admin.publish({ 'clientId' => 'user-123' }, {})
    }.to raise_error(ArgumentError, /data/i)

    # No HTTP request should have been made
    expect(captured_requests.length).to eq(0)
  end

  # UTS: rest/unit/RSH1a/rejects-null-recipient-5
  it 'RSH1a - publish rejects null recipient' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {})
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # DEVIATION: the spec expects an Ably error with code 40000. Admin#publish rejects a
    # nil recipient locally with a plain ArgumentError, which has no code.
    expect {
      client.push.admin.publish(nil, { 'notification' => { 'title' => 'Test' } })
    }.to raise_error(ArgumentError, /recipient/i)

    expect(captured_requests.length).to eq(0)
  end

  # UTS: rest/unit/RSH1a/server-error-propagated-6
  it 'RSH1a - publish propagates server error' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(400, {
          'error' => {
            'code' => 40000,
            'statusCode' => 400,
            'message' => 'Invalid recipient'
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    expect {
      client.push.admin.publish(
        { 'transportType' => 'invalid' },
        { 'notification' => { 'title' => 'Test' } }
      )
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40000)
      expect(error.status).to eq(400)
    }
  end
end
