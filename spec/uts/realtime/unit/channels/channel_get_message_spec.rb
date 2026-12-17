# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_get_message.md in ably/specification.
#
# Spec points: RTL28
#
# get_message is a REST-style call: the realtime client makes it over HTTP, served here by a
# MockHttpClient, and returns what the REST client returns.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_get_message' do
  # UTS: realtime/unit/RTL28/identical-to-rest-0
  it 'RTL28 - RealtimeChannel#getMessage is identical to RestChannel#getMessage' do
    # NOTE: the specification gives no steps here. It says the tests of
    # uts/rest/unit/channel/get_message.md (RSL11) apply to RealtimeChannel#getMessage. This
    # test applies the core of them to a realtime channel: RSL11b's GET to
    # /channels/{channel}/messages/{serial} and RSL11c's decoded Message. The full RSL11 set
    # is in spec/uts/rest/unit/channel/get_message_spec.rb.
    channel_name = "test-RTL28-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, {
          'id' => 'msg-id-1',
          'name' => 'test-event',
          'data' => 'hello world',
          'serial' => 'serial-xyz',
          'clientId' => 'client-1',
          'timestamp' => 1700000000000,
          'version' => {
            'serial' => 'version-serial-1',
            'timestamp' => 1700000000000,
            'clientId' => 'client-1'
          }
        })
      end
    )
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    msg = channel.get_message('serial-xyz')

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.url.path).to eq('/channels/' + encode_uri_component(channel_name) + '/messages/serial-xyz')

    expect(msg).to be_a(Ably::Models::Message)
    expect(msg.id).to eq('msg-id-1')
    expect(msg.name).to eq('test-event')
    expect(msg.data).to eq('hello world')
    expect(msg.serial).to eq('serial-xyz')
    expect(msg.client_id).to eq('client-1')
    expect(as_ms(msg.timestamp)).to eq(1700000000000)
    expect(msg.version.serial).to eq('version-serial-1')
    close_client(client)
  end
end
