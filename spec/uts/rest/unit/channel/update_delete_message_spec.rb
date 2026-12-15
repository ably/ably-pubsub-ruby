# frozen_string_literal: true

# Derived from uts/rest/unit/channel/update_delete_message.md in ably/specification.
#
# Spec points: RSL15, RSL15a, RSL15b, RSL15b1, RSL15b7, RSL15c, RSL15d, RSL15e, RSL15f

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/channel/update_delete_message' do
  # UTS: rest/unit/RSL15b/update-sends-patch-update-0
  it 'RSL15b, RSL15b1 - updateMessage sends PATCH with action MESSAGE_UPDATE' do
    channel_name = "test-RSL15-update-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.update_message(
      Ably::Models::Message.new(serial: 'msg-serial-1', name: 'updated', data: 'new-data')
    )

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('PATCH')
    expect(request.url.path).to eq('/channels/' + encode_uri_component(channel_name) + '/messages/msg-serial-1')

    body = JSON.parse(request.body)
    expect(body['action']).to eq(1) # MESSAGE_UPDATE numeric value
    expect(body['name']).to eq('updated')
    expect(body['data']).to eq('new-data')
  end

  # UTS: rest/unit/RSL15b/delete-sends-patch-delete-1
  it 'RSL15b, RSL15b1 - deleteMessage sends PATCH with action MESSAGE_DELETE' do
    channel_name = "test-RSL15-delete-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.delete_message(Ably::Models::Message.new(serial: 'msg-serial-1'))

    request = captured_requests[0]
    expect(request.method).to eq('PATCH')
    expect(request.url.path).to eq('/channels/' + encode_uri_component(channel_name) + '/messages/msg-serial-1')

    body = JSON.parse(request.body)
    expect(body['action']).to eq(2) # MESSAGE_DELETE numeric value
  end

  # UTS: rest/unit/RSL15b/append-sends-patch-append-2
  it 'RSL15b, RSL15b1 - appendMessage sends PATCH with action MESSAGE_APPEND' do
    channel_name = "test-RSL15-append-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.append_message(Ably::Models::Message.new(serial: 'msg-serial-1', data: 'appended-data'))

    request = captured_requests[0]
    expect(request.method).to eq('PATCH')
    expect(request.url.path).to eq('/channels/' + encode_uri_component(channel_name) + '/messages/msg-serial-1')

    body = JSON.parse(request.body)
    expect(body['action']).to eq(5) # MESSAGE_APPEND numeric value
    expect(body['data']).to eq('appended-data')
  end

  # UTS: rest/unit/RSL15b7/version-set-with-operation-0
  it 'RSL15b7 - version set to MessageOperation when provided' do
    channel_name = "test-RSL15b7-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.update_message(
      Ably::Models::Message.new(serial: 's1', data: 'updated'),
      Ably::Models::MessageOperation.new(
        client_id: 'user1',
        description: 'fixed typo',
        metadata: { 'reason' => 'typo' }
      )
    )

    body = JSON.parse(captured_requests[0].body)
    expect(body).to include('version')
    expect(body['version']['clientId']).to eq('user1')
    expect(body['version']['description']).to eq('fixed typo')
    expect(body['version']['metadata']['reason']).to eq('typo')
  end

  # UTS: rest/unit/RSL15b7/version-absent-no-operation-1
  it 'RSL15b7 - version absent when no MessageOperation provided' do
    channel_name = "test-RSL15b7-absent-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.update_message(Ably::Models::Message.new(serial: 's1', data: 'updated'))

    body = JSON.parse(captured_requests[0].body)
    expect(body).not_to include('version')
  end

  # UTS: rest/unit/RSL15c/no-mutate-user-message-0
  it 'RSL15c - does not mutate user-supplied Message' do
    channel_name = "test-RSL15c-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    original_msg = Ably::Models::Message.new(serial: 's1', name: 'orig', data: 'original-data')

    channel.update_message(original_msg)

    # Original message must not have been mutated
    expect(original_msg.action).to be_nil # No action was set on original
    expect(original_msg.name).to eq('orig')
    expect(original_msg.data).to eq('original-data')

    # But the request body should contain the action
    body = JSON.parse(captured_requests[0].body)
    expect(body['action']).to eq(1) # MESSAGE_UPDATE
  end

  # UTS: rest/unit/RSL15e/returns-update-delete-result-0
  it 'RSL15e - returns UpdateDeleteResult on success' do
    channel_name = "test-RSL15e-#{random_id}"

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, { 'versionSerial' => 'version-serial-abc' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    result = channel.update_message(Ably::Models::Message.new(serial: 's1', data: 'updated'))

    expect(result).to be_a(Ably::Models::UpdateDeleteResult)
    expect(result.version_serial).to eq('version-serial-abc')
  end

  # UTS: rest/unit/RSL15e/null-version-serial-1
  it 'RSL15e - UpdateDeleteResult with null versionSerial' do
    channel_name = "test-RSL15e-null-#{random_id}"

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, { 'versionSerial' => nil })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    result = channel.update_message(Ably::Models::Message.new(serial: 's1', data: 'updated'))

    expect(result).to be_a(Ably::Models::UpdateDeleteResult)
    expect(result.version_serial).to be_nil
  end

  # UTS: rest/unit/RSL15f/params-sent-as-querystring-0
  it 'RSL15f - params sent as querystring' do
    channel_name = "test-RSL15f-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    channel.update_message(
      Ably::Models::Message.new(serial: 's1', data: 'updated'),
      nil,
      { 'key' => 'value', 'num' => '42' }
    )

    request = captured_requests[0]
    expect(request.url.query_params['key']).to eq('value')
    expect(request.url.query_params['num']).to eq('42')
  end

  # UTS: rest/unit/RSL15a/serial-required-throws-error-0
  it 'RSL15a - serial required, throws error if missing',
     deviation: 'a missing serial raises InvalidRequest with no error code, where the spec requires 40003' do
    channel_name = "test-RSL15a-#{random_id}"

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    # updateMessage without serial
    expect { channel.update_message(Ably::Models::Message.new(name: 'x', data: 'y')) }
      .to raise_error(Ably::Exceptions::BaseAblyException) { |error| expect(error.code).to eq(40003) }

    # deleteMessage without serial
    expect { channel.delete_message(Ably::Models::Message.new(name: 'x')) }
      .to raise_error(Ably::Exceptions::BaseAblyException) { |error| expect(error.code).to eq(40003) }

    # appendMessage without serial
    expect { channel.append_message(Ably::Models::Message.new(data: 'y')) }
      .to raise_error(Ably::Exceptions::BaseAblyException) { |error| expect(error.code).to eq(40003) }
  end

  # UTS: rest/unit/RSL15d/body-encoded-per-rsl4-0
  it 'RSL15d - request body encoded per RSL4 (message data encoding)' do
    channel_name = "test-RSL15d-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    # JSON object data should be encoded per RSL4
    channel.update_message(Ably::Models::Message.new(serial: 's1', data: { 'key' => 'value' }))

    body = JSON.parse(captured_requests[0].body)

    # JSON data should be JSON-encoded as a string with encoding field
    expect(body['data']).to be_a(String) # JSON-encoded string
    expect(body['encoding']).to eq('json')
    expect(JSON.parse(body['data'])).to eq({ 'key' => 'value' })
  end

  # UTS: rest/unit/RSL15b/serial-url-encoded-path-3
  it 'RSL15b - serial URL-encoded in path' do
    channel_name = "test-RSL15b-encode-#{random_id}"
    captured_requests = []
    serial_with_special_chars = 'serial/special:chars'

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    channel.update_message(Ably::Models::Message.new(serial: serial_with_special_chars, data: 'updated'))

    request = captured_requests[0]
    expect(request.url.path).to eq(
      '/channels/' + encode_uri_component(channel_name) + '/messages/' + encode_uri_component(serial_with_special_chars)
    )
  end
end
