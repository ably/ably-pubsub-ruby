# frozen_string_literal: true

# Derived from uts/rest/unit/channel/annotations.md in ably/specification.
#
# Spec points: RSL10, RSAN1, RSAN1a, RSAN1a2, RSAN1a3, RSAN1c, RSAN1c1, RSAN1c2, RSAN1c3,
# RSAN1c4, RSAN1c5, RSAN1c6, RSAN2, RSAN2a, RSAN3, RSAN3a, RSAN3b, RSAN3c
#
# ably-ruby implements neither RestChannel#annotations nor RestAnnotations, so every test
# here is translated against the API RSL10 and RSAN describe, as Channel#annotations and
# Ably::PubSub::Http::Annotations, and gated as a deviation. An annotation is written as
# a Hash, which RSAN1a2 allows ("any language-idiomatic representation").

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/channel/annotations' do
  not_implemented = 'RestChannel#annotations and RestAnnotations (RSL10, RSAN1-RSAN3) are not implemented'

  # UTS: rest/unit/RSL10/annotations-attribute-type-0
  it 'RSL10 - channel.annotations returns RestAnnotations', deviation: not_implemented do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, {}) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test-RSL10')

    expect(channel.annotations).to be_a(Ably::PubSub::Http::Annotations)
  end

  # UTS: rest/unit/RSAN1c6/publish-post-annotation-create-0
  it 'RSAN1c6, RSAN1c1, RSAN1c2 - publish sends POST with ANNOTATION_CREATE to correct endpoint',
     deviation: not_implemented do
    channel_name = "test-RSAN1-publish-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {})
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.annotations.publish('msg-serial-1', { type: 'com.example.reaction', name: 'like' })

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('POST')
    expect(request.url.path).to eq(
      '/channels/' + encode_uri_component(channel_name) + '/messages/msg-serial-1/annotations'
    )

    body = JSON.parse(request.body)
    expect(body).to be_a(Array)
    expect(body.length).to eq(1)

    annotation = body[0]
    expect(annotation['action']).to eq(0) # ANNOTATION_CREATE numeric value
    expect(annotation['messageSerial']).to eq('msg-serial-1')
    expect(annotation['type']).to eq('com.example.reaction')
    expect(annotation['name']).to eq('like')
  end

  # UTS: rest/unit/RSAN1a3/publish-type-required-0
  it 'RSAN1a3 - publish validates type is required', deviation: not_implemented do
    channel_name = "test-RSAN1a3-#{random_id}"

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(201, {}) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    # Annotation without type
    expect { channel.annotations.publish('msg-serial-1', { name: 'like' }) }
      .to raise_error(Ably::Exceptions::BaseAblyException) { |error| expect(error.code).to eq(40003) }
  end

  # UTS: rest/unit/RSAN1c3/annotation-data-encoded-0
  it 'RSAN1c3 - annotation data encoded per RSL4', deviation: not_implemented do
    channel_name = "test-RSAN1c3-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {})
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.annotations.publish('msg-serial-1', {
      type: 'com.example.data',
      data: { 'key' => 'value', 'nested' => { 'a' => 1 } }
    })

    body = JSON.parse(captured_requests[0].body)
    annotation = body[0]

    # JSON data should be encoded as a string with encoding field
    expect(annotation['data']).to be_a(String)
    expect(annotation['encoding']).to eq('json')
    expect(JSON.parse(annotation['data'])).to eq({ 'key' => 'value', 'nested' => { 'a' => 1 } })
  end

  # UTS: rest/unit/RSAN1c4/idempotent-id-generated-0
  it 'RSAN1c4 - idempotent ID generated when enabled', deviation: not_implemented do
    channel_name = "test-RSAN1c4-enabled-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {})
      end
    )
    client = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      use_binary_protocol: false,
      idempotent_rest_publishing: true
    )
    channel = client.channels.get(channel_name)

    channel.annotations.publish('msg-serial-1', { type: 'com.example.reaction' })

    body = JSON.parse(captured_requests[0].body)
    annotation = body[0]

    expect(annotation).to include('id')
    annotation_id = annotation['id']

    # Format: <base64>:0
    parts = annotation_id.split(':')
    expect(parts.length).to eq(2)
    # NOTE: RSAN1c4 names no base64 alphabet; the specification asks for the URL-safe one.
    # See the RSL1k1 message-id-format spec error in the deviations.
    expect(parts[0]).to match(/\A[A-Za-z0-9_-]+\z/)
    expect(parts[0].length).to be >= 12 # At least 9 bytes base64 encoded
    expect(parts[1]).to eq('0')
  end

  # UTS: rest/unit/RSAN1c4/idempotent-id-not-generated-1
  it 'RSAN1c4 - idempotent ID not generated when disabled', deviation: not_implemented do
    channel_name = "test-RSAN1c4-disabled-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {})
      end
    )
    client = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      use_binary_protocol: false,
      idempotent_rest_publishing: false
    )
    channel = client.channels.get(channel_name)

    channel.annotations.publish('msg-serial-1', { type: 'com.example.reaction' })

    body = JSON.parse(captured_requests[0].body)
    annotation = body[0]

    expect(annotation).not_to include('id')
  end

  # UTS: rest/unit/RSAN2a/delete-post-annotation-delete-0
  it 'RSAN2a - delete sends POST with ANNOTATION_DELETE', deviation: not_implemented do
    channel_name = "test-RSAN2-delete-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {})
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.annotations.delete('msg-serial-1', { type: 'com.example.reaction', name: 'like' })

    request = captured_requests[0]
    expect(request.method).to eq('POST')
    expect(request.url.path).to eq(
      '/channels/' + encode_uri_component(channel_name) + '/messages/msg-serial-1/annotations'
    )

    body = JSON.parse(request.body)
    expect(body).to be_a(Array)
    expect(body.length).to eq(1)

    annotation = body[0]
    expect(annotation['action']).to eq(1) # ANNOTATION_DELETE numeric value
    expect(annotation['messageSerial']).to eq('msg-serial-1')
    expect(annotation['type']).to eq('com.example.reaction')
    expect(annotation['name']).to eq('like')
  end

  # UTS: rest/unit/RSAN3b/get-sends-get-0
  it 'RSAN3b - get sends GET to correct endpoint', deviation: not_implemented do
    channel_name = "test-RSAN3-get-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          {
            'id' => 'ann-1',
            'action' => 0,
            'type' => 'com.example.reaction',
            'name' => 'like',
            'clientId' => 'user-1',
            'serial' => 'ann-serial-1',
            'messageSerial' => 'msg-serial-1',
            'timestamp' => 1700000000000
          }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    channel.annotations.get('msg-serial-1')

    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.url.path).to eq(
      '/channels/' + encode_uri_component(channel_name) + '/messages/msg-serial-1/annotations'
    )
  end

  # UTS: rest/unit/RSAN3c/get-returns-paginated-result-0
  it 'RSAN3c - get returns PaginatedResult of Annotations', deviation: not_implemented do
    channel_name = "test-RSAN3c-#{random_id}"

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, [
          {
            'id' => 'ann-1',
            'action' => 0,
            'type' => 'com.example.reaction',
            'name' => 'like',
            'clientId' => 'user-1',
            'count' => 1,
            'data' => 'thumbs-up',
            'serial' => 'ann-serial-1',
            'messageSerial' => 'msg-serial-1',
            'timestamp' => 1700000000000,
            'extras' => { 'custom' => 'metadata' }
          },
          {
            'id' => 'ann-2',
            'action' => 0,
            'type' => 'com.example.reaction',
            'name' => 'heart',
            'clientId' => 'user-2',
            'serial' => 'ann-serial-2',
            'messageSerial' => 'msg-serial-1',
            'timestamp' => 1700000001000
          }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(channel_name)

    result = channel.annotations.get('msg-serial-1')

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to eq(2)

    ann1 = result.items[0]
    expect(ann1).to be_a(Ably::Models::Annotation)
    expect(ann1.id).to eq('ann-1')
    expect(ann1.action).to eq(:annotation_create)
    expect(ann1.type).to eq('com.example.reaction')
    expect(ann1.name).to eq('like')
    expect(ann1.client_id).to eq('user-1')
    expect(ann1.count).to eq(1)
    expect(ann1.data).to eq('thumbs-up')
    expect(ann1.serial).to eq('ann-serial-1')
    expect(ann1.message_serial).to eq('msg-serial-1')
    expect((ann1.timestamp.to_f * 1000).round).to eq(1700000000000)
    expect(ann1.extras['custom']).to eq('metadata')

    ann2 = result.items[1]
    expect(ann2.name).to eq('heart')
    expect(ann2.client_id).to eq('user-2')
  end

  # UTS: rest/unit/RSAN3b/get-params-querystring-1
  it 'RSAN3b - get passes params as querystring', deviation: not_implemented do
    channel_name = "test-RSAN3b-params-#{random_id}"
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

    channel.annotations.get('msg-serial-1', { 'limit' => '50' })

    request = captured_requests[0]
    expect(request.url.query_params['limit']).to eq('50')
  end
end
