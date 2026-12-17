# frozen_string_literal: true

# Derived from uts/realtime/unit/presence/realtime_presence_history.md in ably/specification.
#
# Spec points: RTP12, RTP12a, RTP12c, RTP12d
#
# The specification's MockRest is the harness's UTS::MockHttpClient: the realtime client
# makes the history request over HTTP, on the calling thread.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/presence/realtime_presence_history' do
  # UTS: realtime/unit/RTP12a/history-supports-rest-params-0
  it 'RTP12a - history supports same params as RestPresence#history' do
    channel_name = "test-RTP12a-#{random_id}"

    captured_history_requests = []
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    # Mock the REST history endpoint
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_history_requests << req
        req.respond_with(200, [])
      end
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    _result = channel.presence.history(
      start: 1000,
      end: 2000,
      direction: 'backwards',
      limit: 50
    )

    expect(captured_history_requests.length).to eq(1)
    expect(captured_history_requests[0].url.path).to eq("/channels/#{encode_uri_component(channel_name)}/presence/history")
    expect(captured_history_requests[0].url.query_params['start']).to eq('1000')
    expect(captured_history_requests[0].url.query_params['end']).to eq('2000')
    expect(captured_history_requests[0].url.query_params['direction']).to eq('backwards')
    expect(captured_history_requests[0].url.query_params['limit']).to eq('50')

    close_client(client)
  end

  # UTS: realtime/unit/RTP12c/history-returns-paginated-result-0
  it 'RTP12c - history returns PaginatedResult' do
    channel_name = "test-RTP12c-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        mock_ws.send_to_client(action: :attached, channel: channel_name) if msg.action == :attach
      end
    )

    # The REST API returns presence actions as numbers on the wire
    # (ABSENT=0, PRESENT=1, ENTER=2, LEAVE=3, UPDATE=4).
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, [
          { 'action' => 2, 'clientId' => 'alice', 'timestamp' => 1000 },
          { 'action' => 4, 'clientId' => 'alice', 'timestamp' => 2000 },
          { 'action' => 3, 'clientId' => 'alice', 'timestamp' => 3000 }
        ])
      end
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'fake.key:secret', auto_connect: false)
    channel = client.channels.get(channel_name)

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    result = channel.presence.history

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to eq(3)
    expect(result.items[0].client_id).to eq('alice')
    expect(result.items[0].action).to eq(:enter)
    expect(result.items[2].action).to eq(:leave)

    close_client(client)
  end
end
