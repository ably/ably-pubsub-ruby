# frozen_string_literal: true

# Derived from uts/rest/unit/channel/message_versions.md in ably/specification.
#
# Spec points: RSL14, RSL14a, RSL14a1, RSL14b, RSL14c
#
# ably-ruby does not implement RestChannel#getMessageVersions, so every test here is
# translated against the API RSL14 describes, as Channel#get_message_versions, and gated
# as a deviation.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/channel/message_versions' do
  # UTS: rest/unit/RSL14b/get-correct-endpoint-0
  it 'RSL14b - getMessageVersions sends GET to correct endpoint',
     deviation: 'RestChannel#getMessageVersions (RSL14) is not implemented' do
    channel_name = "test-RSL14b-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          {
            'name' => 'evt',
            'data' => 'v2-data',
            'serial' => 'msg-serial-1',
            'action' => 1,
            'version' => { 'serial' => 'vs2', 'timestamp' => 1700000002000 }
          },
          {
            'name' => 'evt',
            'data' => 'v1-data',
            'serial' => 'msg-serial-1',
            'action' => 0,
            'version' => { 'serial' => 'vs1', 'timestamp' => 1700000001000 }
          }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    channel.get_message_versions('msg-serial-1')

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.url.path).to eq('/channels/' + encode_uri_component(channel_name) + '/messages/msg-serial-1/versions')
  end

  # UTS: rest/unit/RSL14c/returns-paginated-result-0
  it 'RSL14c - getMessageVersions returns PaginatedResult of Messages',
     deviation: 'RestChannel#getMessageVersions (RSL14) is not implemented' do
    channel_name = "test-RSL14c-#{random_id}"

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, [
          {
            'name' => 'evt',
            'data' => 'updated-data',
            'serial' => 'msg-serial-1',
            'action' => 1,
            'version' => {
              'serial' => 'vs2',
              'timestamp' => 1700000002000,
              'clientId' => 'user-1',
              'description' => 'edit'
            }
          },
          {
            'name' => 'evt',
            'data' => 'original-data',
            'serial' => 'msg-serial-1',
            'action' => 0,
            'version' => {
              'serial' => 'vs1',
              'timestamp' => 1700000001000
            }
          }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    result = channel.get_message_versions('msg-serial-1')

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to eq(2)

    expect(result.items[0]).to be_a(Ably::Models::Message)
    expect(result.items[0].data).to eq('updated-data')
    expect(result.items[0].action).to eq(:message_update)
    expect(result.items[0].version.serial).to eq('vs2')
    expect(result.items[0].version.description).to eq('edit')

    expect(result.items[1].data).to eq('original-data')
    expect(result.items[1].action).to eq(:message_create)
  end

  # UTS: rest/unit/RSL14a/params-as-querystring-0
  it 'RSL14a - getMessageVersions passes params as querystring',
     deviation: 'RestChannel#getMessageVersions (RSL14) is not implemented' do
    channel_name = "test-RSL14a-params-#{random_id}"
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

    channel.get_message_versions('msg-serial-1', { 'direction' => 'backwards', 'limit' => '10' })

    request = captured_requests[0]
    expect(request.url.query_params['direction']).to eq('backwards')
    expect(request.url.query_params['limit']).to eq('10')
  end
end
