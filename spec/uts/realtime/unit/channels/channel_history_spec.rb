# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_history.md in ably/specification.
#
# Spec points: RTL10, RTL10a, RTL10b, RTL10c
#
# history is a REST-style call: the realtime client makes it over HTTP, served here by a
# MockHttpClient, and returns what the REST client returns.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_history' do
  # UTS: realtime/unit/RTL10a/supports-rest-params-0
  it 'RTL10a - RealtimeChannel#history supports all RestChannel#history params' do
    # NOTE: the specification gives no steps here. It says the tests of
    # uts/rest/unit/channel/history.md (RSL2) apply to RealtimeChannel#history. This test
    # applies the core of them to a realtime channel: RSL2b's query parameters and RSL2a's
    # PaginatedResult of Messages (RTL10c). The full RSL2 set is in
    # spec/uts/rest/unit/channel/history_spec.rb.
    channel_name = "test-RTL10a-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          { 'id' => 'msg1', 'name' => 'event1', 'data' => 'data1', 'timestamp' => 1000 },
          { 'id' => 'msg2', 'name' => 'event2', 'data' => 'data2', 'timestamp' => 2000 }
        ])
      end
    )
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    test_cases = [
      { parameter: 'start', value: 1234567890000 },
      { parameter: 'end', value: 1234567899999 },
      { parameter: 'direction', value: 'backwards' },
      { parameter: 'direction', value: 'forwards' },
      { parameter: 'limit', value: 50 }
    ]

    test_cases.each do |test_case|
      captured_requests.clear

      params = {}
      params[test_case[:parameter].to_sym] = test_case[:value]

      channel.history(params)

      request = captured_requests[0]
      expect(request.method).to eq('GET')
      expect(request.url.path).to eq('/channels/' + encode_uri_component(channel_name) + '/messages')
      expect(request.url.query_params[test_case[:parameter]]).to eq(test_case[:value].to_s)
    end

    result = channel.history

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items).to be_a(Array)
    expect(result.items.length).to eq(2)

    expect(result.items[0]).to be_a(Ably::Models::Message)
    expect(result.items[0].id).to eq('msg1')
    expect(result.items[0].name).to eq('event1')
    expect(result.items[0].data).to eq('data1')
    close_client(client)
  end

  # UTS: realtime/unit/RTL10b/adds-from-serial-0
  it 'RTL10b - untilAttach adds fromSerial query parameter' do
    channel_name = "test-RTL10b-#{random_id}"
    captured_requests = []
    attach_serial = 'serial-abc:0'

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.active_connection.send_to_client(
            action: :attached,
            channel: channel_name,
            channel_serial: attach_serial
          )
        end
      end
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret', auto_connect: false)

    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach
    expect(channel.state).to eq(:attached)

    channel.history(until_attach: true)

    request = captured_requests[0]
    expect(request.url.query_params['fromSerial']).to eq(attach_serial)
    close_client(client)
  end

  # UTS: realtime/unit/RTL10b/errors-when-not-attached-1
  it 'RTL10b - untilAttach errors when not attached' do
    channel_name = "test-RTL10b-err-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    in_background { client.connect }
    await_state(client.connection, :connected)

    expect(channel.state).to eq(:initialized)

    expect { channel.history(until_attach: true) }.to raise_error(Ably::Exceptions::BaseAblyException)
    close_client(client)
  end
end
