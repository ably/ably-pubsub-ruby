# frozen_string_literal: true

# Derived from uts/rest/unit/push/push_channels.md in ably/specification.
#
# Spec points: RSH7, RSH7a, RSH7a1, RSH7a2, RSH7a3, RSH7b, RSH7b1, RSH7b2, RSH7c, RSH7c1,
# RSH7c2, RSH7c3, RSH7d, RSH7d1, RSH7d2, RSH7e
#
# ably-ruby does not support receiving push notifications, so it has no LocalDevice, and
# Client#device and every PushChannel method raise PushNotificationsNotSupported. Every
# test here is written against the API the specification describes and gated. The Ruby
# names follow the methods PushChannel already declares: subscribe_client_id,
# unsubscribe_client_id and get_subscriptions are subscribeClient, unsubscribeClient and
# listSubscriptions.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/push/push_channels' do
  push_channel_deviation = 'PushChannel and LocalDevice are unsupported: the library does not receive push (RSH7, RSH8)'

  # UTS: rest/unit/RSH7a2/subscribe-device-post-0
  it 'RSH7a1, RSH7a2, RSH7a3 - subscribeDevice sends POST with deviceId, channel name, and device auth', deviation: push_channel_deviation do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channel' => 'my-channel', 'deviceId' => 'test-device-001' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    # Configure the local device as a registered push target
    client.device = Ably::Models::LocalDevice.new(
      id: 'test-device-001',
      device_identity_token: 'test-device-identity-token',
      client_id: 'test-client'
    )

    channel = client.channels.get('my-channel')

    channel.push.subscribe_device

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('POST')
    expect(request.url.path).to eq('/push/channelSubscriptions')

    body = JSON.parse(request.body)
    expect(body['channel']).to eq('my-channel')
    expect(body['deviceId']).to eq('test-device-001')

    # RSH7a3 + RSH6a: push device authentication via deviceIdentityToken
    expect(request.headers['X-Ably-DeviceToken']).to eq('test-device-identity-token')
  end

  # UTS: rest/unit/RSH7a1/subscribe-device-no-token-fails-0
  it 'RSH7a1 - subscribeDevice fails if no deviceIdentityToken', deviation: push_channel_deviation do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, {}) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Configure the local device WITHOUT a deviceIdentityToken (not registered)
    client.device = Ably::Models::LocalDevice.new(
      id: 'test-device-001',
      device_identity_token: nil,
      client_id: 'test-client'
    )

    channel = client.channels.get('my-channel')

    expect { channel.push.subscribe_device }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).not_to be_nil
      expect(error.message).to include('deviceIdentityToken')
    }
  end

  # UTS: rest/unit/RSH7b2/subscribe-client-post-0
  it 'RSH7b1, RSH7b2 - subscribeClient sends POST with clientId and channel name', deviation: push_channel_deviation do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channel' => 'my-channel', 'clientId' => 'test-client' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    # Configure the local device with a clientId
    client.device = Ably::Models::LocalDevice.new(
      id: 'test-device-001',
      device_identity_token: 'test-device-identity-token',
      client_id: 'test-client'
    )

    channel = client.channels.get('my-channel')

    channel.push.subscribe_client_id

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('POST')
    expect(request.url.path).to eq('/push/channelSubscriptions')

    body = JSON.parse(request.body)
    expect(body['channel']).to eq('my-channel')
    expect(body['clientId']).to eq('test-client')
  end

  # UTS: rest/unit/RSH7b1/subscribe-client-no-clientid-fails-0
  it 'RSH7b1 - subscribeClient fails if no clientId', deviation: push_channel_deviation do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, {}) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Configure the local device WITHOUT a clientId
    client.device = Ably::Models::LocalDevice.new(
      id: 'test-device-001',
      device_identity_token: 'test-device-identity-token',
      client_id: nil
    )

    channel = client.channels.get('my-channel')

    expect { channel.push.subscribe_client_id }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).not_to be_nil
      expect(error.message).to include('clientId')
    }
  end

  # UTS: rest/unit/RSH7c2/unsubscribe-device-delete-0
  it 'RSH7c1, RSH7c2, RSH7c3 - unsubscribeDevice sends DELETE with deviceId, channel name, and device auth', deviation: push_channel_deviation do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(204, nil)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Configure the local device as a registered push target
    client.device = Ably::Models::LocalDevice.new(
      id: 'test-device-001',
      device_identity_token: 'test-device-identity-token',
      client_id: 'test-client'
    )

    channel = client.channels.get('my-channel')

    channel.push.unsubscribe_device

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('DELETE')
    expect(request.url.path).to eq('/push/channelSubscriptions')
    expect(request.url.query_params['channel']).to eq('my-channel')
    expect(request.url.query_params['deviceId']).to eq('test-device-001')

    # RSH7c3 + RSH6a: push device authentication via deviceIdentityToken
    expect(request.headers['X-Ably-DeviceToken']).to eq('test-device-identity-token')
  end

  # UTS: rest/unit/RSH7c1/unsubscribe-device-no-token-fails-0
  it 'RSH7c1 - unsubscribeDevice fails if no deviceIdentityToken', deviation: push_channel_deviation do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(204, nil) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Configure the local device WITHOUT a deviceIdentityToken (not registered)
    client.device = Ably::Models::LocalDevice.new(
      id: 'test-device-001',
      device_identity_token: nil,
      client_id: 'test-client'
    )

    channel = client.channels.get('my-channel')

    expect { channel.push.unsubscribe_device }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).not_to be_nil
      expect(error.message).to include('deviceIdentityToken')
    }
  end

  # UTS: rest/unit/RSH7d2/unsubscribe-client-delete-0
  it 'RSH7d1, RSH7d2 - unsubscribeClient sends DELETE with clientId and channel name', deviation: push_channel_deviation do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(204, nil)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Configure the local device with a clientId
    client.device = Ably::Models::LocalDevice.new(
      id: 'test-device-001',
      device_identity_token: 'test-device-identity-token',
      client_id: 'test-client'
    )

    channel = client.channels.get('my-channel')

    channel.push.unsubscribe_client_id

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('DELETE')
    expect(request.url.path).to eq('/push/channelSubscriptions')
    expect(request.url.query_params['channel']).to eq('my-channel')
    expect(request.url.query_params['clientId']).to eq('test-client')
  end

  # UTS: rest/unit/RSH7d1/unsubscribe-client-no-clientid-fails-0
  it 'RSH7d1 - unsubscribeClient fails if no clientId', deviation: push_channel_deviation do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(204, nil) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Configure the local device WITHOUT a clientId
    client.device = Ably::Models::LocalDevice.new(
      id: 'test-device-001',
      device_identity_token: 'test-device-identity-token',
      client_id: nil
    )

    channel = client.channels.get('my-channel')

    expect { channel.push.unsubscribe_client_id }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).not_to be_nil
      expect(error.message).to include('clientId')
    }
  end

  # UTS: rest/unit/RSH7e/list-subscriptions-with-filters-0
  it 'RSH7e - listSubscriptions sends GET with channel, deviceId, clientId, and concatFilters', deviation: push_channel_deviation do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          { 'channel' => 'my-channel', 'deviceId' => 'test-device-001' },
          { 'channel' => 'my-channel', 'clientId' => 'test-client' }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Configure the local device with both deviceId and clientId
    client.device = Ably::Models::LocalDevice.new(
      id: 'test-device-001',
      device_identity_token: 'test-device-identity-token',
      client_id: 'test-client'
    )

    channel = client.channels.get('my-channel')

    result = channel.push.get_subscriptions(limit: '10')

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.url.path).to eq('/push/channelSubscriptions')

    # Channel name, device ID, and client ID are automatically included
    expect(request.url.query_params['channel']).to eq('my-channel')
    expect(request.url.query_params['deviceId']).to eq('test-device-001')
    expect(request.url.query_params['clientId']).to eq('test-client')

    # concatFilters must be set to true
    expect(request.url.query_params['concatFilters']).to eq('true')

    # User-provided params are forwarded
    expect(request.url.query_params['limit']).to eq('10')

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to eq(2)
    expect(result.items[0]).to be_a(Ably::Models::PushChannelSubscription)
    expect(result.items[0].channel).to eq('my-channel')
    expect(result.items[0].device_id).to eq('test-device-001')
    expect(result.items[1].client_id).to eq('test-client')
  end

  # UTS: rest/unit/RSH7e/list-subscriptions-omits-clientid-1
  it 'RSH7e - listSubscriptions omits clientId when LocalDevice has no clientId', deviation: push_channel_deviation do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          { 'channel' => 'my-channel', 'deviceId' => 'test-device-001' }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Configure the local device WITHOUT a clientId
    client.device = Ably::Models::LocalDevice.new(
      id: 'test-device-001',
      device_identity_token: 'test-device-identity-token',
      client_id: nil
    )

    channel = client.channels.get('my-channel')

    result = channel.push.get_subscriptions({})

    request = captured_requests[0]
    expect(request.url.query_params['channel']).to eq('my-channel')
    expect(request.url.query_params['deviceId']).to eq('test-device-001')
    expect(request.url.query_params['concatFilters']).to eq('true')
    expect(request.url.query_params).not_to include('clientId')

    expect(result.items.length).to eq(1)
  end
end
