# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_message_versions.md in ably/specification.
#
# Spec points: RTL31
#
# get_message_versions is a REST-style call: the realtime client makes it over HTTP, served
# here by a MockHttpClient, and returns what the REST client returns.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_message_versions' do
  # UTS: realtime/unit/RTL31/identical-to-rest-0
  it 'RTL31 - RealtimeChannel#getMessageVersions is identical to RestChannel#getMessageVersions' do
    # NOTE: the specification gives no steps here. It says the tests of
    # uts/rest/unit/channel/message_versions.md (RSL14) apply to
    # RealtimeChannel#getMessageVersions. This test applies the core of them to a realtime
    # channel: RSL14b's GET to /channels/{channel}/messages/{serial}/versions and RSL14c's
    # PaginatedResult of Messages. The full RSL14 set is in
    # spec/uts/rest/unit/channel/message_versions_spec.rb.
    channel_name = "test-RTL31-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          {
            'name' => 'evt',
            'data' => 'updated-data',
            'serial' => 'msg-serial-1',
            'action' => 1,
            'version' => { 'serial' => 'vs2', 'timestamp' => 1700000002000 }
          },
          {
            'name' => 'evt',
            'data' => 'original-data',
            'serial' => 'msg-serial-1',
            'action' => 0,
            'version' => { 'serial' => 'vs1', 'timestamp' => 1700000001000 }
          }
        ])
      end
    )
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    result = channel.get_message_versions('msg-serial-1')

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.url.path).to eq('/channels/' + encode_uri_component(channel_name) + '/messages/msg-serial-1/versions')

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to eq(2)
    expect(result.items[0]).to be_a(Ably::Models::Message)
    expect(result.items[0].data).to eq('updated-data')
    expect(result.items[0].version.serial).to eq('vs2')
    expect(result.items[1].data).to eq('original-data')
    expect(result.items[1].version.serial).to eq('vs1')
    close_client(client)
  end
end
