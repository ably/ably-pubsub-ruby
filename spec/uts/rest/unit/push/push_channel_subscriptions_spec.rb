# frozen_string_literal: true

# Derived from uts/rest/unit/push/push_channel_subscriptions.md in ably/specification.
#
# Spec points: RSH1c, RSH1c1, RSH1c2, RSH1c3, RSH1c4, RSH1c5

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/push/push_channel_subscriptions' do
  # UTS: rest/unit/RSH1c1/list-filtered-by-channel-0
  it 'RSH1c1 - list returns paginated PushChannelSubscription filtered by channel' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          { 'channel' => 'my-channel', 'deviceId' => 'device-001' },
          { 'channel' => 'my-channel', 'clientId' => 'client-abc' }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.push.admin.channel_subscriptions.list(channel: 'my-channel')

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.url.path).to eq('/push/channelSubscriptions')
    expect(request.url.query_params['channel']).to eq('my-channel')

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to eq(2)
    expect(result.items[0]).to be_a(Ably::Models::PushChannelSubscription)
    expect(result.items[0].channel).to eq('my-channel')
    expect(result.items[0].device_id).to eq('device-001')
    expect(result.items[1].client_id).to eq('client-abc')
  end

  # UTS: rest/unit/RSH1c1/list-filtered-by-device-client-1
  it 'RSH1c1 - list filters by deviceId and clientId' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          { 'channel' => 'notifications', 'deviceId' => 'device-001' }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.push.admin.channel_subscriptions.list(
      device_id: 'device-001',
      client_id: 'client-abc'
    )

    expect(captured_requests[0].url.query_params['deviceId']).to eq('device-001')
    expect(captured_requests[0].url.query_params['clientId']).to eq('client-abc')
    expect(result.items.length).to eq(1)
  end

  # UTS: rest/unit/RSH1c1/list-with-limit-param-2
  it 'RSH1c1 - list supports limit for pagination' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          { 'channel' => 'ch-1', 'deviceId' => 'device-001' }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # DEVIATION: the spec lists with only a limit and expects limit=5 on the request.
    # ChannelSubscriptions#list deliberately requires a channel, client_id or device_id
    # filter and raises ArgumentError before any request is made without one.
    expect { client.push.admin.channel_subscriptions.list(limit: '5') }.to raise_error(ArgumentError, /filter/)

    expect(captured_requests).to be_empty
  end

  # UTS: rest/unit/RSH1c2/list-channels-paginated-0
  it 'RSH1c2 - listChannels returns paginated channel names' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, ['channel-1', 'channel-2', 'channel-3'])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.push.admin.channel_subscriptions.list_channels({})

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.url.path).to eq('/push/channels')

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to eq(3)
    expect(result.items[0]).to eq('channel-1')
    expect(result.items[1]).to eq('channel-2')
    expect(result.items[2]).to eq('channel-3')
  end

  # UTS: rest/unit/RSH1c2/list-channels-with-limit-1
  it 'RSH1c2 - listChannels supports limit and pagination' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, ['channel-1'])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.push.admin.channel_subscriptions.list_channels(limit: '1')

    expect(captured_requests[0].url.query_params['limit']).to eq('1')
    expect(result.items.length).to eq(1)
  end

  # UTS: rest/unit/RSH1c3/save-post-subscription-0
  it 'RSH1c3 - save issues POST with PushChannelSubscription',
     deviation: 'save returns the HTTP response, not PushChannelSubscription' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channel' => 'my-channel', 'deviceId' => 'device-001' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    subscription = Ably::Models::PushChannelSubscription.new(
      channel: 'my-channel',
      device_id: 'device-001'
    )

    result = client.push.admin.channel_subscriptions.save(subscription)

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('POST')
    expect(request.url.path).to eq('/push/channelSubscriptions')

    body = JSON.parse(request.body)
    expect(body['channel']).to eq('my-channel')
    expect(body['deviceId']).to eq('device-001')

    expect(result).to be_a(Ably::Models::PushChannelSubscription)
    expect(result.channel).to eq('my-channel')
    expect(result.device_id).to eq('device-001')
  end

  # UTS: rest/unit/RSH1c3/save-updates-existing-1
  it 'RSH1c3 - save updates existing subscription',
     deviation: 'save returns the HTTP response, not PushChannelSubscription' do
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        request_count += 1
        if request_count == 1
          req.respond_with(200, { 'channel' => 'my-channel', 'clientId' => 'client-abc' })
        else
          req.respond_with(200, { 'channel' => 'my-channel', 'clientId' => 'client-abc' })
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    subscription = Ably::Models::PushChannelSubscription.new(
      channel: 'my-channel',
      client_id: 'client-abc'
    )

    result1 = client.push.admin.channel_subscriptions.save(subscription)
    result2 = client.push.admin.channel_subscriptions.save(subscription)

    expect(request_count).to eq(2)
    expect(result1.channel).to eq('my-channel')
    expect(result2.channel).to eq('my-channel')
  end

  # UTS: rest/unit/RSH1c3/save-error-propagated-2
  it 'RSH1c3 - save propagates server error' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(400, {
          'error' => {
            'code' => 40000,
            'statusCode' => 400,
            'message' => 'Invalid subscription'
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    subscription = Ably::Models::PushChannelSubscription.new(
      channel: 'my-channel',
      device_id: 'device-001'
    )

    expect { client.push.admin.channel_subscriptions.save(subscription) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40000)
      expect(error.status).to eq(400)
    }
  end

  # UTS: rest/unit/RSH1c4/remove-delete-clientid-0
  it 'RSH1c4 - remove issues DELETE with clientId subscription attributes' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(204, nil)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    subscription = Ably::Models::PushChannelSubscription.new(
      channel: 'my-channel',
      client_id: 'client-abc'
    )

    client.push.admin.channel_subscriptions.remove(subscription)

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('DELETE')
    expect(request.url.path).to eq('/push/channelSubscriptions')
    expect(request.url.query_params['channel']).to eq('my-channel')
    expect(request.url.query_params['clientId']).to eq('client-abc')
  end

  # UTS: rest/unit/RSH1c4/remove-delete-deviceid-1
  it 'RSH1c4 - remove issues DELETE with deviceId subscription attributes' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(204, nil)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    subscription = Ably::Models::PushChannelSubscription.new(
      channel: 'my-channel',
      device_id: 'device-001'
    )

    client.push.admin.channel_subscriptions.remove(subscription)

    expect(captured_requests[0].method).to eq('DELETE')
    expect(captured_requests[0].url.path).to eq('/push/channelSubscriptions')
    expect(captured_requests[0].url.query_params['channel']).to eq('my-channel')
    expect(captured_requests[0].url.query_params['deviceId']).to eq('device-001')
  end

  # UTS: rest/unit/RSH1c4/remove-nonexistent-succeeds-2
  it 'RSH1c4 - remove succeeds for nonexistent subscription' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(204, nil) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    subscription = Ably::Models::PushChannelSubscription.new(
      channel: 'nonexistent-channel',
      client_id: 'nonexistent-client'
    )

    # Should not raise: the server returns success even for nonexistent subscriptions
    expect { client.push.admin.channel_subscriptions.remove(subscription) }.not_to raise_error
  end

  # UTS: rest/unit/RSH1c5/remove-where-clientid-0
  it 'RSH1c5 - removeWhere issues DELETE with clientId param' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(204, nil)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.push.admin.channel_subscriptions.remove_where(client_id: 'client-abc')

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('DELETE')
    expect(request.url.path).to eq('/push/channelSubscriptions')
    expect(request.url.query_params['clientId']).to eq('client-abc')
  end

  # UTS: rest/unit/RSH1c5/remove-where-deviceid-1
  it 'RSH1c5 - removeWhere issues DELETE with deviceId param' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(204, nil)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.push.admin.channel_subscriptions.remove_where(device_id: 'device-001')

    expect(captured_requests[0].method).to eq('DELETE')
    expect(captured_requests[0].url.path).to eq('/push/channelSubscriptions')
    expect(captured_requests[0].url.query_params['deviceId']).to eq('device-001')
  end

  # UTS: rest/unit/RSH1c5/remove-where-no-match-succeeds-2
  it 'RSH1c5 - removeWhere succeeds with no matching subscriptions' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(204, nil) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Should not raise: the server returns success even with no matching subscriptions
    expect { client.push.admin.channel_subscriptions.remove_where(client_id: 'nonexistent-client') }.not_to raise_error
  end
end
