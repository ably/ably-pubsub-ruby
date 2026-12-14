# frozen_string_literal: true

# Derived from uts/rest/unit/channel/rest_channel_attributes.md in ably/specification.
#
# Spec points: RSL7, RSL8, RSL8a, RSL9, CHD2, CHD2a, CHD2b, CHS2, CHS2a, CHS2b, CHO2, CHO2a,
# CHM2, CHM2a, CHM2b, CHM2c, CHM2d, CHM2e, CHM2f, CHM2g, CHM2h

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/channel/rest_channel_attributes' do
  # UTS: rest/unit/RSL9/channel-name-attribute-0
  it 'RSL9 - RestChannel name attribute' do
    # The specification installs no mock; this client makes no request.
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    channel = client.channels.get('my-channel')
    expect(channel.name).to eq('my-channel')

    # Also works with special characters
    channel2 = client.channels.get('namespace:channel-name')
    expect(channel2.name).to eq('namespace:channel-name')
  end

  # UTS: rest/unit/RSL7/setoptions-updates-options-0
  it 'RSL7 - setOptions updates channel options' do
    # The specification installs no mock; this client makes no request.
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    channel = client.channels.get('test-RSL7')

    # setOptions completes without error (indicates success)
    expect { channel.set_options(Ably::Models::ChannelOptions.new({})) }.not_to raise_error
  end

  # UTS: rest/unit/RSL7/setoptions-stores-options-1
  it 'RSL7 - setOptions stores new options' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    channel = client.channels.get('test-RSL7-store')

    # Set options — the specification verifies only that the call succeeds.
    expect { channel.set_options(Ably::Models::ChannelOptions.new({})) }.not_to raise_error
  end

  # UTS: rest/unit/RSL8/status-get-correct-endpoint-0
  it 'RSL8 - status makes GET request to correct endpoint' do
    captured_request = nil

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_request = req
        req.respond_with(200, {
          'channelId' => 'test-RSL8',
          'status' => {
            'isActive' => true,
            'occupancy' => {
              'metrics' => {
                'connections' => 0,
                'publishers' => 0,
                'subscribers' => 0,
                'presenceConnections' => 0,
                'presenceMembers' => 0,
                'presenceSubscribers' => 0
              }
            }
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    channel = client.channels.get('test-RSL8')

    channel.status

    # Correct HTTP method and path
    expect(captured_request).not_to be_nil
    expect(captured_request.method).to eq('GET')
    expect(captured_request.url.path).to end_with('/channels/test-RSL8')
  end

  # UTS: rest/unit/RSL8/status-special-chars-encoded-1
  it 'RSL8 - status with special characters in channel name',
     deviation: 'channel names are form-encoded in the path, so a space becomes "+" rather than "%20"' do
    captured_request = nil

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_request = req
        req.respond_with(200, {
          'channelId' => 'namespace:my channel',
          'status' => {
            'isActive' => true,
            'occupancy' => {
              'metrics' => {
                'connections' => 0,
                'publishers' => 0,
                'subscribers' => 0,
                'presenceConnections' => 0,
                'presenceMembers' => 0,
                'presenceSubscribers' => 0
              }
            }
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    channel = client.channels.get('namespace:my channel')

    channel.status

    expect(captured_request).not_to be_nil
    expect(captured_request.method).to eq('GET')
    # Channel name must be URI-encoded in the path
    expect(captured_request.url.path).to end_with('/channels/' + encode_uri_component('namespace:my channel'))
  end

  # UTS: rest/unit/RSL8a/status-returns-channel-details-0
  it 'RSL8a - status returns ChannelDetails object' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, {
          'channelId' => 'test-RSL8a',
          'status' => {
            'isActive' => true,
            'occupancy' => {
              'metrics' => {
                'connections' => 5,
                'publishers' => 2,
                'subscribers' => 3,
                'presenceConnections' => 1,
                'presenceMembers' => 1,
                'presenceSubscribers' => 0
              }
            }
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    channel = client.channels.get('test-RSL8a')

    result = channel.status

    # Result is a ChannelDetails object (CHD1)
    expect(result).to be_a(Ably::Models::ChannelDetails)

    # CHD2a: channelId attribute
    expect(result.channel_id).to eq('test-RSL8a')

    # CHD2b: status attribute is a ChannelStatus (CHS1)
    expect(result.status).not_to be_nil
    expect(result.status.is_active).to eq(true)

    # CHS2b: occupancy metrics
    expect(result.status.occupancy).not_to be_nil
    expect(result.status.occupancy.metrics.connections).to eq(5)
    expect(result.status.occupancy.metrics.publishers).to eq(2)
    expect(result.status.occupancy.metrics.subscribers).to eq(3)
  end

  # UTS: rest/unit/CHM2/parses-all-metrics-fields-0
  it 'CHD2, CHS2, CHO2, CHM2 - status() response parses all ChannelMetrics fields',
     deviation: 'ChannelMetrics has no object_publishers or object_subscribers (CHM2g, CHM2h)' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, {
          'channelId' => 'test-CHM2-all-fields',
          'status' => {
            'isActive' => true,
            'occupancy' => {
              'metrics' => {
                'connections' => 10,
                'presenceConnections' => 7,
                'presenceMembers' => 4,
                'presenceSubscribers' => 3,
                'publishers' => 6,
                'subscribers' => 8,
                'objectPublishers' => 2,
                'objectSubscribers' => 5
              }
            }
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    channel = client.channels.get('test-CHM2-all-fields')

    result = channel.status

    # CHD2a: channelId
    expect(result.channel_id).to eq('test-CHM2-all-fields')

    # CHD2b + CHS2a: status.isActive
    expect(result.status).not_to be_nil
    expect(result.status.is_active).to eq(true)

    # CHS2b + CHO2a: occupancy.metrics
    expect(result.status.occupancy).not_to be_nil
    expect(result.status.occupancy.metrics).not_to be_nil

    metrics = result.status.occupancy.metrics

    expect(metrics.connections).to eq(10) # CHM2a
    expect(metrics.presence_connections).to eq(7) # CHM2b
    expect(metrics.presence_members).to eq(4) # CHM2c
    expect(metrics.presence_subscribers).to eq(3) # CHM2d
    expect(metrics.publishers).to eq(6) # CHM2e
    expect(metrics.subscribers).to eq(8) # CHM2f
    expect(metrics.object_publishers).to eq(2) # CHM2g
    expect(metrics.object_subscribers).to eq(5) # CHM2h
  end

  # UTS: rest/unit/CHM2/zero-and-missing-metrics-1
  it 'CHM2 - status() response with zero and missing metric fields',
     deviation: 'ChannelMetrics has no object_publishers or object_subscribers (CHM2g, CHM2h)' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        # Response omits objectPublishers and objectSubscribers (CHM2g, CHM2h)
        # to simulate an older server that does not include these fields.
        # All other metrics are explicitly zero.
        req.respond_with(200, {
          'channelId' => 'test-CHM2-defaults',
          'status' => {
            'isActive' => false,
            'occupancy' => {
              'metrics' => {
                'connections' => 0,
                'presenceConnections' => 0,
                'presenceMembers' => 0,
                'presenceSubscribers' => 0,
                'publishers' => 0,
                'subscribers' => 0
              }
            }
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    channel = client.channels.get('test-CHM2-defaults')

    result = channel.status

    # CHD2a: channelId
    expect(result.channel_id).to eq('test-CHM2-defaults')

    # CHS2a: isActive can be false
    expect(result.status.is_active).to eq(false)

    metrics = result.status.occupancy.metrics

    # CHM2a-f: explicit zero values are parsed correctly
    expect(metrics.connections).to eq(0)
    expect(metrics.presence_connections).to eq(0)
    expect(metrics.presence_members).to eq(0)
    expect(metrics.presence_subscribers).to eq(0)
    expect(metrics.publishers).to eq(0)
    expect(metrics.subscribers).to eq(0)

    # CHM2g-h: missing fields default to 0
    expect(metrics.object_publishers).to eq(0)
    expect(metrics.object_subscribers).to eq(0)
  end
end
