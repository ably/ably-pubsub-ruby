# frozen_string_literal: true

# Derived from uts/rest/unit/channel/publish_result.md in ably/specification.
#
# Spec points: RSL1n, RSL1n1, PBR1, PBR2a

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/channel/publish_result' do
  # UTS: rest/unit/RSL1n/publish-result-single-message-0
  it 'RSL1n - publish() returns PublishResult with serials (single message)' do
    channel_name = "test-RSL1n-single-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['serial-abc'] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    result = channel.publish('event', 'hello')

    expect(result).to be_a(Ably::Models::PublishResult)
    expect(result.serials).to be_a(Array)
    expect(result.serials.length).to eq(1)
    expect(result.serials[0]).to eq('serial-abc')
  end

  # UTS: rest/unit/RSL1n/publish-result-batch-serials-1
  it 'RSL1n - publish() returns PublishResult with serials (batch)' do
    channel_name = "test-RSL1n-batch-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => %w[s1 s2 s3] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    messages = [
      Ably::Models::Message.new(name: 'event1', data: 'data1'),
      Ably::Models::Message.new(name: 'event2', data: 'data2'),
      Ably::Models::Message.new(name: 'event3', data: 'data3')
    ]
    result = channel.publish(messages)

    expect(result).to be_a(Ably::Models::PublishResult)
    expect(result.serials.length).to eq(3)
    expect(result.serials[0]).to eq('s1')
    expect(result.serials[1]).to eq('s2')
    expect(result.serials[2]).to eq('s3')
  end

  # UTS: rest/unit/RSL1n/publish-result-null-serial-2
  it 'RSL1n - publish() returns PublishResult with null serial (conflated message)' do
    channel_name = "test-RSL1n-null-#{random_id}"

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(201, { 'serials' => [nil, 's2'] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    messages = [
      Ably::Models::Message.new(name: 'event1', data: 'data1'),
      Ably::Models::Message.new(name: 'event2', data: 'data2')
    ]
    result = channel.publish(messages)

    expect(result.serials.length).to eq(2)
    expect(result.serials[0]).to be_nil
    expect(result.serials[1]).to eq('s2')
  end
end
