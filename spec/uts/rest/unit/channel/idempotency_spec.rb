# frozen_string_literal: true

# Derived from uts/rest/unit/channel/idempotency.md in ably/specification.
#
# Spec points: RSL1k, RSL1k1, RSL1k2, RSL1k3, RSL1k4, RSL1k5

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/channel/idempotency' do
  # UTS: rest/unit/RSL1k1/idempotent-default-true-0
  it 'RSL1k1 - idempotentRestPublishing default' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # Library Version >= 1.2: the default is true
    expect(client.idempotent_rest_publishing).to eq(true)
  end

  # UTS: rest/unit/RSL1k1/message-id-format-1
  it 'RSL1k1 - message ID format when idempotent publishing enabled',
     spec_error: 'RSL1k1 names no base64 alphabet, but the test demands the URL-safe one' do
    # The SDK encodes with the standard base64 alphabet, so whether its id matches the
    # URL-safe pattern is down to chance. The random bytes are pinned to ones whose
    # standard encoding holds '+', so the spec error shows on every run.
    allow(SecureRandom).to receive(:random_bytes) { |n| ("\xFB\xEF\xBE".b * n)[0, n] }

    channel_name = "test-RSL1k1-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
    client = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      use_binary_protocol: false,
      idempotent_rest_publishing: true
    )
    channel = client.channels.get(channel_name)

    channel.publish('event', 'data')

    request = captured_requests[0]
    body = published_messages(request)[0]

    expect(body).to include('id')
    message_id = body['id']

    # Format: <base64>:<serial>
    parts = message_id.split(':')
    expect(parts.length).to eq(2)

    # First part is base64-encoded (url-safe)
    expect(parts[0]).to match(/\A[A-Za-z0-9_-]+\z/)
    expect(parts[0].length).to be >= 12 # At least 9 bytes base64 encoded

    # Second part is a serial number (starting from 0)
    expect(parts[1]).to eq('0')
  end

  # UTS: rest/unit/RSL1k1/serial-increments-batch-2
  it 'RSL1k1 - serial increments for batch publish' do
    channel_name = "test-RSL1k1-batch-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => %w[s1 s2 s3] })
      end
    )
    client = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      use_binary_protocol: false,
      idempotent_rest_publishing: true
    )
    channel = client.channels.get(channel_name)

    messages = [
      Ably::Models::Message.new(name: 'event1', data: 'data1'),
      Ably::Models::Message.new(name: 'event2', data: 'data2'),
      Ably::Models::Message.new(name: 'event3', data: 'data3')
    ]
    channel.publish(messages)

    request = captured_requests[0]
    body = JSON.parse(request.body)

    # All messages should share the same base but different serials
    base_ids = []
    serials = []

    body.each do |msg|
      parts = msg['id'].split(':')
      base_ids << parts[0]
      serials << Integer(parts[1])
    end

    # Same base for all messages in batch
    expect(base_ids).to all(eq(base_ids[0]))

    # Sequential serials starting from 0
    expect(serials).to eq([0, 1, 2])
  end

  # UTS: rest/unit/RSL1k1/unique-base-ids-3
  it 'RSL1k1 - separate publishes get unique base IDs' do
    channel_name = "test-RSL1k1-unique-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
    client = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      use_binary_protocol: false,
      idempotent_rest_publishing: true
    )
    channel = client.channels.get(channel_name)

    channel.publish('event1', 'data1')
    channel.publish('event2', 'data2')

    body1 = published_messages(captured_requests[0])[0]
    body2 = published_messages(captured_requests[1])[0]

    base1 = body1['id'].split(':')[0]
    base2 = body2['id'].split(':')[0]

    # Different publish calls should have different base IDs
    expect(base1).not_to eq(base2)
  end

  # UTS: rest/unit/RSL1k1/no-id-when-disabled-4
  it 'RSL1k1 - no ID generated when idempotent publishing disabled' do
    channel_name = "test-RSL1k1-disabled-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
    client = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      use_binary_protocol: false,
      idempotent_rest_publishing: false
    )
    channel = client.channels.get(channel_name)

    channel.publish('event', 'data')

    request = captured_requests[0]
    body = published_messages(request)[0]

    # No automatic ID should be added
    expect(body).not_to include('id')
  end

  # UTS: rest/unit/RSL1k/client-id-preserved-0
  it 'RSL1k2 - client-supplied ID preserved' do
    channel_name = "test-RSL1k-preserved-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
    client = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      use_binary_protocol: false,
      idempotent_rest_publishing: true # Even with this enabled
    )
    channel = client.channels.get(channel_name)

    channel.publish(Ably::Models::Message.new(id: 'my-custom-id', name: 'event', data: 'data'))

    request = captured_requests[0]
    body = published_messages(request)[0]

    # Client-supplied ID should be preserved exactly
    expect(body['id']).to eq('my-custom-id')
  end

  # UTS: rest/unit/RSL1k1/same-id-on-retry-5
  it 'RSL1k1 - same ID used on retry' do
    channel_name = "test-RSL1k1-retry-#{random_id}"
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1

        # First request fails with retryable error
        if request_count == 1
          req.respond_with(500, { 'error' => { 'code' => 50000 } })
        else
          # Retry succeeds
          req.respond_with(201, { 'serials' => ['s1'] })
        end
      end
    )
    client = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      use_binary_protocol: false,
      idempotent_rest_publishing: true
    )
    channel = client.channels.get(channel_name)

    channel.publish('event', 'data')

    expect(request_count).to eq(2)

    body1 = published_messages(captured_requests[0])[0]
    body2 = published_messages(captured_requests[1])[0]

    # Same ID should be used for retry
    expect(body1['id']).to eq(body2['id'])
  end

  # UTS: rest/unit/RSL1k/mixed-ids-in-batch-1
  it 'RSL1k3 - mixed client-supplied and absent IDs in batch' do
    channel_name = "test-RSL1k-mixed-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => %w[s1 s2 s3] })
      end
    )
    client = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      use_binary_protocol: false,
      idempotent_rest_publishing: true
    )
    channel = client.channels.get(channel_name)

    messages = [
      Ably::Models::Message.new(id: 'client-id-1', name: 'event1', data: 'data1'),
      Ably::Models::Message.new(name: 'event2', data: 'data2'), # No ID - preserved as absent, none generated (RSL1k3)
      Ably::Models::Message.new(id: 'client-id-2', name: 'event3', data: 'data3')
    ]
    channel.publish(messages)

    request = captured_requests[0]
    body = JSON.parse(request.body)

    # Client IDs preserved
    expect(body[0]['id']).to eq('client-id-1')
    expect(body[2]['id']).to eq('client-id-2')

    # RSL1k3: an absent id is preserved as absent
    expect(body[1]).not_to include('id')
  end
end
