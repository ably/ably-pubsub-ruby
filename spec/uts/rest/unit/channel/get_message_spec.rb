# frozen_string_literal: true

# Derived from uts/rest/unit/channel/get_message.md in ably/specification.
#
# Spec points: RSL11, RSL11a, RSL11a1, RSL11b, RSL11c
#
# ably-ruby does not implement RestChannel#getMessage, so every test here is translated
# against the API RSL11 describes, as Channel#get_message, and gated as a deviation.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/channel/get_message' do
  # UTS: rest/unit/RSL11b/get-correct-endpoint-0
  it 'RSL11b - getMessage sends GET to correct endpoint',
     deviation: 'RestChannel#getMessage (RSL11) is not implemented' do
    channel_name = "test-RSL11b-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, {
          'name' => 'evt',
          'data' => 'hello',
          'serial' => 'msg-serial-123',
          'timestamp' => 1700000000000
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    channel.get_message('msg-serial-123')

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.url.path).to eq('/channels/' + encode_uri_component(channel_name) + '/messages/msg-serial-123')
    expect(request.body).to be_empty
  end

  # UTS: rest/unit/RSL11c/returns-decoded-message-0
  it 'RSL11c - getMessage returns decoded Message',
     deviation: 'RestChannel#getMessage (RSL11) is not implemented' do
    channel_name = "test-RSL11c-#{random_id}"

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, {
          'id' => 'msg-id-1',
          'name' => 'test-event',
          'data' => 'hello world',
          'serial' => 'serial-xyz',
          'clientId' => 'client-1',
          'timestamp' => 1700000000000,
          'extras' => { 'push' => { 'notification' => { 'title' => 'Test' } } },
          'version' => {
            'serial' => 'version-serial-1',
            'timestamp' => 1700000000000,
            'clientId' => 'client-1'
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    msg = channel.get_message('serial-xyz')

    expect(msg).to be_a(Ably::Models::Message)
    expect(msg.id).to eq('msg-id-1')
    expect(msg.name).to eq('test-event')
    expect(msg.data).to eq('hello world')
    expect(msg.serial).to eq('serial-xyz')
    expect(msg.client_id).to eq('client-1')
    expect((msg.timestamp.to_f * 1000).round).to eq(1700000000000)
    expect(msg.version.serial).to eq('version-serial-1')
  end

  # UTS: rest/unit/RSL11b/url-encodes-serial-1
  it 'RSL11b - getMessage URL-encodes serial in path',
     deviation: 'RestChannel#getMessage (RSL11) is not implemented' do
    channel_name = "test-RSL11b-encode-#{random_id}"
    captured_requests = []
    serial_with_special_chars = 'serial/with:special+chars'

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, {
          'name' => 'evt',
          'data' => 'hello',
          'serial' => serial_with_special_chars
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    channel.get_message(serial_with_special_chars)

    request = captured_requests[0]
    expect(request.url.path).to eq(
      '/channels/' + encode_uri_component(channel_name) + '/messages/' + encode_uri_component(serial_with_special_chars)
    )
  end

  # UTS: rest/unit/RSL11a/missing-serial-error-0
  it 'RSL11a - getMessage with missing serial throws error',
     deviation: 'RestChannel#getMessage (RSL11) is not implemented' do
    channel_name = "test-RSL11a-error-#{random_id}"

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, {})
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    # Empty string serial
    expect { channel.get_message('') }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40003)
    }
  end
end
