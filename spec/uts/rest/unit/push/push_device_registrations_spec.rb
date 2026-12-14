# frozen_string_literal: true

# Derived from uts/rest/unit/push/push_device_registrations.md in ably/specification.
#
# Spec points: RSH1b, RSH1b1, RSH1b2, RSH1b3, RSH1b4, RSH1b5

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/push/push_device_registrations' do
  # UTS: rest/unit/RSH1b1/get-device-details-0
  it 'RSH1b1 - get returns DeviceDetails for known device' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, {
          'id' => 'device-001',
          'clientId' => 'client-abc',
          'formFactor' => 'phone',
          'platform' => 'ios',
          'metadata' => { 'model' => 'iPhone 14' },
          'push' => {
            'recipient' => { 'transportType' => 'apns', 'deviceToken' => 'token-123' },
            'state' => 'Active'
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    device = client.push.admin.device_registrations.get('device-001')

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.url.path).to eq('/push/deviceRegistrations/' + encode_uri_component('device-001'))

    expect(device).to be_a(Ably::Models::DeviceDetails)
    expect(device.id).to eq('device-001')
    expect(device.client_id).to eq('client-abc')
    expect(device.form_factor).to eq('phone')
    expect(device.platform).to eq('ios')
    expect(device.metadata['model']).to eq('iPhone 14')
    expect(device.push.recipient['transportType']).to eq('apns')
    expect(device.push.state).to eq('Active')
  end

  # UTS: rest/unit/RSH1b1/get-unknown-device-error-1
  it 'RSH1b1 - get returns error for unknown device' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(404, {
          'error' => {
            'code' => 40400,
            'statusCode' => 404,
            'message' => 'Device not found'
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    expect { client.push.admin.device_registrations.get('nonexistent-device') }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40400)
      expect(error.status).to eq(404)
    }
  end

  # UTS: rest/unit/RSH1b1/get-url-encodes-deviceid-2
  it 'RSH1b1 - get URL-encodes deviceId', deviation: 'device ids are interpolated into push paths unescaped' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, {
          'id' => 'device/with special:chars',
          'platform' => 'ios',
          'formFactor' => 'phone',
          'push' => {
            'recipient' => {},
            'state' => 'Active'
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.push.admin.device_registrations.get('device/with special:chars')

    expect(captured_requests[0].url.path).to eq('/push/deviceRegistrations/' + encode_uri_component('device/with special:chars'))
  end

  # UTS: rest/unit/RSH1b2/list-filtered-by-deviceid-0
  it 'RSH1b2 - list returns paginated DeviceDetails filtered by deviceId' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          {
            'id' => 'device-001',
            'clientId' => 'client-abc',
            'platform' => 'ios',
            'formFactor' => 'phone',
            'push' => { 'recipient' => {}, 'state' => 'Active' }
          }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.push.admin.device_registrations.list(device_id: 'device-001')

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.url.path).to eq('/push/deviceRegistrations')
    expect(request.url.query_params['deviceId']).to eq('device-001')

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to eq(1)
    expect(result.items[0]).to be_a(Ably::Models::DeviceDetails)
    expect(result.items[0].id).to eq('device-001')
  end

  # UTS: rest/unit/RSH1b2/list-filtered-by-clientid-1
  it 'RSH1b2 - list returns paginated DeviceDetails filtered by clientId' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          {
            'id' => 'device-001',
            'clientId' => 'client-abc',
            'platform' => 'ios',
            'formFactor' => 'phone',
            'push' => { 'recipient' => {}, 'state' => 'Active' }
          },
          {
            'id' => 'device-002',
            'clientId' => 'client-abc',
            'platform' => 'android',
            'formFactor' => 'tablet',
            'push' => { 'recipient' => {}, 'state' => 'Active' }
          }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    result = client.push.admin.device_registrations.list(client_id: 'client-abc')

    expect(captured_requests[0].url.query_params['clientId']).to eq('client-abc')
    expect(result.items.length).to eq(2)
    expect(result.items[0].client_id).to eq('client-abc')
    expect(result.items[1].client_id).to eq('client-abc')
  end

  # UTS: rest/unit/RSH1b2/list-with-limit-param-2
  it 'RSH1b2 - list supports limit for pagination' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          {
            'id' => 'device-001',
            'platform' => 'ios',
            'formFactor' => 'phone',
            'push' => { 'recipient' => {}, 'state' => 'Active' }
          }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.push.admin.device_registrations.list(limit: '2')

    expect(captured_requests[0].url.query_params['limit']).to eq('2')
  end

  # UTS: rest/unit/RSH1b3/save-put-device-details-0
  it 'RSH1b3 - save issues PUT with DeviceDetails', deviation: 'save returns the HTTP response, not DeviceDetails' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, {
          'id' => 'device-001',
          'clientId' => 'client-abc',
          'platform' => 'ios',
          'formFactor' => 'phone',
          'metadata' => {},
          'push' => {
            'recipient' => { 'transportType' => 'apns', 'deviceToken' => 'token-123' },
            'state' => 'Active'
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    device = Ably::Models::DeviceDetails.new(
      id: 'device-001',
      client_id: 'client-abc',
      platform: 'ios',
      form_factor: 'phone',
      push: Ably::Models::DevicePushDetails.new(
        recipient: { 'transportType' => 'apns', 'deviceToken' => 'token-123' }
      )
    )

    result = client.push.admin.device_registrations.save(device)

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('PUT')
    expect(request.url.path).to eq('/push/deviceRegistrations/' + encode_uri_component('device-001'))

    body = JSON.parse(request.body)
    expect(body['id']).to eq('device-001')
    expect(body['clientId']).to eq('client-abc')
    expect(body['platform']).to eq('ios')
    expect(body['formFactor']).to eq('phone')
    expect(body['push']['recipient']['transportType']).to eq('apns')

    expect(result).to be_a(Ably::Models::DeviceDetails)
    expect(result.id).to eq('device-001')
    expect(result.push.state).to eq('Active')
  end

  # UTS: rest/unit/RSH1b3/save-updates-existing-1
  it 'RSH1b3 - save updates existing device', deviation: 'save returns the HTTP response, not DeviceDetails' do
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        request_count += 1
        if request_count == 1
          # First save: initial registration
          req.respond_with(200, {
            'id' => 'device-001',
            'platform' => 'ios',
            'formFactor' => 'phone',
            'push' => {
              'recipient' => { 'transportType' => 'apns', 'deviceToken' => 'token-old' },
              'state' => 'Active'
            }
          })
        else
          # Second save: update
          req.respond_with(200, {
            'id' => 'device-001',
            'platform' => 'ios',
            'formFactor' => 'phone',
            'push' => {
              'recipient' => { 'transportType' => 'apns', 'deviceToken' => 'token-new' },
              'state' => 'Active'
            }
          })
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    device = Ably::Models::DeviceDetails.new(
      id: 'device-001',
      platform: 'ios',
      form_factor: 'phone',
      push: Ably::Models::DevicePushDetails.new(
        recipient: { 'transportType' => 'apns', 'deviceToken' => 'token-old' }
      )
    )

    result1 = client.push.admin.device_registrations.save(device)

    updated_device = Ably::Models::DeviceDetails.new(
      id: 'device-001',
      platform: 'ios',
      form_factor: 'phone',
      push: Ably::Models::DevicePushDetails.new(
        recipient: { 'transportType' => 'apns', 'deviceToken' => 'token-new' }
      )
    )

    result2 = client.push.admin.device_registrations.save(updated_device)

    expect(result1.push.recipient['deviceToken']).to eq('token-old')
    expect(result2.push.recipient['deviceToken']).to eq('token-new')
    expect(request_count).to eq(2)
  end

  # UTS: rest/unit/RSH1b3/save-error-propagated-2
  it 'RSH1b3 - save propagates server error' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(400, {
          'error' => {
            'code' => 40000,
            'statusCode' => 400,
            'message' => 'Invalid device details'
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    device = Ably::Models::DeviceDetails.new(
      id: 'device-001',
      platform: 'ios',
      form_factor: 'phone',
      push: Ably::Models::DevicePushDetails.new(recipient: {})
    )

    expect { client.push.admin.device_registrations.save(device) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40000)
      expect(error.status).to eq(400)
    }
  end

  # UTS: rest/unit/RSH1b4/remove-delete-device-0
  it 'RSH1b4 - remove issues DELETE for device' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(204, nil)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.push.admin.device_registrations.remove('device-001')

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('DELETE')
    expect(request.url.path).to eq('/push/deviceRegistrations/' + encode_uri_component('device-001'))
  end

  # UTS: rest/unit/RSH1b4/remove-nonexistent-succeeds-1
  it 'RSH1b4 - remove succeeds for nonexistent device' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(204, nil) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Should not raise: the server returns success even for nonexistent devices
    expect { client.push.admin.device_registrations.remove('nonexistent-device') }.not_to raise_error
  end

  # UTS: rest/unit/RSH1b5/remove-where-clientid-0
  it 'RSH1b5 - removeWhere issues DELETE with clientId param' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(204, nil)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.push.admin.device_registrations.remove_where(client_id: 'client-abc')

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('DELETE')
    expect(request.url.path).to eq('/push/deviceRegistrations')
    expect(request.url.query_params['clientId']).to eq('client-abc')
  end

  # UTS: rest/unit/RSH1b5/remove-where-deviceid-1
  it 'RSH1b5 - removeWhere issues DELETE with deviceId param' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(204, nil)
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.push.admin.device_registrations.remove_where(device_id: 'device-001')

    expect(captured_requests[0].method).to eq('DELETE')
    expect(captured_requests[0].url.path).to eq('/push/deviceRegistrations')
    expect(captured_requests[0].url.query_params['deviceId']).to eq('device-001')
  end

  # UTS: rest/unit/RSH1b5/remove-where-no-match-succeeds-2
  it 'RSH1b5 - removeWhere succeeds with no matching devices' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(204, nil) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Should not raise: the server returns success even with no matching devices
    expect { client.push.admin.device_registrations.remove_where(client_id: 'nonexistent-client') }.not_to raise_error
  end
end
