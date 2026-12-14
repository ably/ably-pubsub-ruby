# frozen_string_literal: true

# Derived from uts/rest/unit/batch_publish.md in ably/specification.
#
# Spec points: RSC22, RSC22c, RSC22d, BSP2a, BSP2b, BPR2a, BPR2b, BPR2c, BPF2a, BPF2b
#
# ably-ruby has no batch publish API. Every test is written against the API the
# specification describes, rendered idiomatically: +Client#batch_publish(spec)+, where a
# BatchPublishSpec is a Hash of +channels:+ and +messages:+ (as +Channel#publish+ takes
# Hashes for messages), returning an +Ably::Models::BatchResult+ (+success_count+,
# +failure_count+, +results+) for one spec or an Array of them for an Array of specs. Its
# results are +Ably::Models::BatchPublishSuccessResult+ (+channel+, +message_id+,
# +serials+) or +Ably::Models::BatchPublishFailureResult+ (+channel+, +error+). Each test
# is gated as a deviation; see spec/uts/deviations.md.
#
# UTS SPEC ERROR: the specification's mocks answer in the legacy response format, a flat
# array of per-channel results, which the server sends only below protocol version 3.
# ably-ruby sends X-Ably-Version 5 (CSV2b, RSC7e), to which the server answers with an
# array holding one BatchResult envelope (BAR2) per spec sent, and batch_presence.md
# describes that envelope. RSC22b's single-spec overload extracts the one element. Every
# fixture is corrected to that shape through +batch_response+, and the assertions stand
# as written. See spec/uts/deviations.md.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/batch_publish' do
  unimplemented = 'batch_publish (RSC22) is not implemented'

  def success_result(channel, message_id = 'msg', serials = ['s1'])
    { 'channel' => channel, 'messageId' => message_id, 'serials' => serials }
  end

  # One spec's BatchResult envelope (BAR2) holding the per-channel +results+ given.
  def batch_result(*results)
    failure_count = results.count { |result| result.key?('error') }
    {
      'successCount' => results.length - failure_count,
      'failureCount' => failure_count,
      'results' => results
    }
  end

  # What the server answers a batch publish with: an array of BatchResult envelopes, one
  # per spec, each spec given as its per-channel results.
  def batch_response(*specs_results)
    specs_results.map { |results| batch_result(*results) }
  end

  # A MockHttpClient that appends each request to +captured_requests+ and answers it with
  # +status+ and +body+.
  def capturing_mock(captured_requests, status, body)
    UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(status, body)
      end
    )
  end

  def message(attributes)
    Ably::Models::Message.new(attributes)
  end

  # RSC22c - batchPublish sends POST to /messages

  # UTS: rest/unit/RSC22c/single-spec-post-messages-0
  it 'RSC22c1 - Single BatchPublishSpec sends POST to /messages', deviation: unimplemented do
    channel_name_1 = "test-RSC22c1-a-#{random_id}"
    channel_name_2 = "test-RSC22c1-b-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201,
                               batch_response([success_result(channel_name_1), success_result(channel_name_2)]))
    client = rest_client(mock_http, use_binary_protocol: false)

    client.batch_publish(
      channels: [channel_name_1, channel_name_2],
      messages: [message(name: 'event', data: 'hello')]
    )

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.method).to eq('POST')
    expect(request.path).to eq('/messages')

    body = JSON.parse(request.body)
    expect(body['channels']).to eq([channel_name_1, channel_name_2])
    expect(body['messages'].length).to eq(1)
    expect(body['messages'][0]['name']).to eq('event')
    expect(body['messages'][0]['data']).to eq('hello')
  end

  # UTS: rest/unit/RSC22c/array-specs-post-messages-0
  it 'RSC22c2 - Array of BatchPublishSpecs sends POST to /messages', deviation: unimplemented do
    channel_name_1 = "test-RSC22c2-a-#{random_id}"
    channel_name_2 = "test-RSC22c2-b-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201,
                               batch_response([success_result(channel_name_1)], [success_result(channel_name_2)]))
    client = rest_client(mock_http, use_binary_protocol: false)

    client.batch_publish([
      { channels: [channel_name_1], messages: [message(name: 'e1', data: 'd1')] },
      { channels: [channel_name_2], messages: [message(name: 'e2', data: 'd2')] }
    ])

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.method).to eq('POST')
    expect(request.path).to eq('/messages')

    body = JSON.parse(request.body)
    expect(body).to be_a(Array)
    expect(body.length).to eq(2)
    expect(body[0]['channels']).to eq([channel_name_1])
    expect(body[0]['messages'][0]['name']).to eq('e1')
    expect(body[0]['messages'][0]['data']).to eq('d1')
    expect(body[1]['channels']).to eq([channel_name_2])
    expect(body[1]['messages'][0]['name']).to eq('e2')
    expect(body[1]['messages'][0]['data']).to eq('d2')
  end

  # UTS: rest/unit/RSC22c/single-spec-single-result-0
  it 'RSC22c3 - Single spec returns single BatchResult', deviation: unimplemented do
    channel_name = "test-RSC22c3-#{random_id}"
    # UTS SPEC ERROR: the specification's mock body is the bare result object; corrected to
    # the array of envelopes the server sends (see the file header).
    mock_http = capturing_mock([], 201,
                               batch_response([{ 'channel' => channel_name, 'messageId' => 'msg123', 'serials' => ['serial1'] }]))
    client = rest_client(mock_http)

    result = client.batch_publish(
      channels: [channel_name],
      messages: [message(name: 'event', data: 'hello')]
    )

    expect(result).to be_a(Ably::Models::BatchResult)
    expect(result).not_to be_a(Array)
    expect(result.results.length).to eq(1)
    expect(result.results[0]).to be_a(Ably::Models::BatchPublishSuccessResult)
    expect(result.results[0].channel).to eq(channel_name)
    expect(result.results[0].message_id).to eq('msg123')
  end

  # UTS: rest/unit/RSC22c/array-specs-array-results-0
  it 'RSC22c4 - Array of specs returns array of BatchResults', deviation: unimplemented do
    channel_name_1 = "test-RSC22c4-a-#{random_id}"
    channel_name_2 = "test-RSC22c4-b-#{random_id}"
    mock_http = capturing_mock([], 201, batch_response(
      [{ 'channel' => channel_name_1, 'messageId' => 'msg1', 'serials' => ['s1'] }],
      [{ 'channel' => channel_name_2, 'messageId' => 'msg2', 'serials' => ['s2'] }]
    ))
    client = rest_client(mock_http)

    results = client.batch_publish([
      { channels: [channel_name_1], messages: [message(name: 'e1', data: 'd1')] },
      { channels: [channel_name_2], messages: [message(name: 'e2', data: 'd2')] }
    ])

    expect(results).to be_a(Array)
    expect(results.length).to eq(2)
    expect(results).to all(be_a(Ably::Models::BatchResult))
    expect(results[0].results[0].channel).to eq(channel_name_1)
    expect(results[0].results[0].message_id).to eq('msg1')
    expect(results[1].results[0].channel).to eq(channel_name_2)
    expect(results[1].results[0].message_id).to eq('msg2')
  end

  # UTS: rest/unit/RSC22c/multiple-channels-multiple-results-0
  it 'RSC22c5 - Multiple channels in spec produces multiple results', deviation: unimplemented do
    channel_name_1 = "test-RSC22c5-a-#{random_id}"
    channel_name_2 = "test-RSC22c5-b-#{random_id}"
    channel_name_3 = "test-RSC22c5-c-#{random_id}"
    mock_http = capturing_mock([], 201, batch_response([
      success_result(channel_name_1, 'msg1', ['s1']),
      success_result(channel_name_2, 'msg2', ['s2']),
      success_result(channel_name_3, 'msg3', ['s3'])
    ]))
    client = rest_client(mock_http)

    result = client.batch_publish(
      channels: [channel_name_1, channel_name_2, channel_name_3],
      messages: [message(name: 'event', data: 'hello')]
    )

    expect(result.results.length).to eq(3)
    expect(result.results.map(&:channel)).to eq([channel_name_1, channel_name_2, channel_name_3])
  end

  # UTS: rest/unit/RSC22c/messages-encoded-per-rsl4-0
  it 'RSC22c6 - Messages are encoded according to RSL4', deviation: unimplemented do
    channel_name = "test-RSC22c6-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201, batch_response([success_result(channel_name)]))
    client = rest_client(mock_http, use_binary_protocol: false)

    client.batch_publish(
      channels: [channel_name],
      messages: [
        message(name: 'string', data: 'plain text'),
        message(name: 'binary', data: "\x01\x02\x03".b),
        message(name: 'json', data: { 'key' => 'value' })
      ]
    )

    expect(captured_requests.length).to eq(1)
    messages = JSON.parse(captured_requests[0].body)['messages']

    # String: data as-is, no encoding
    expect(messages[0]['data']).to eq('plain text')
    expect(messages[0]['encoding']).to be_nil

    # Binary: base64 encoded, encoding: "base64"
    expect(messages[1]['data']).to eq(Base64.strict_encode64("\x01\x02\x03".b))
    expect(messages[1]['encoding']).to eq('base64')

    # JSON: JSON stringified, encoding: "json"
    expect(messages[2]['data']).to be_a(String)
    expect(JSON.parse(messages[2]['data'])).to eq('key' => 'value')
    expect(messages[2]['encoding']).to eq('json')
  end

  # UTS: rest/unit/RSC22c/uses-configured-auth-0
  it 'RSC22c7 - Request uses correct authentication', deviation: unimplemented do
    # Token auth
    channel_name = "test-RSC22c7-#{random_id}"
    token = 'test-token-string'
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201, batch_response([success_result(channel_name)]))
    client = rest_client(mock_http, token: token)

    client.batch_publish(channels: [channel_name], messages: [message(name: 'event', data: 'hello')])

    expect(captured_requests.length).to eq(1)
    expect(captured_requests[0].method).to eq('POST')
    # NOTE: RSA3b lets the token be Base64-encoded in the Bearer header, and ably-ruby
    # encodes it, so "Bearer <token>" is read as the token in that form.
    expect(captured_requests[0].headers['Authorization']).to eq("Bearer #{Base64.strict_encode64(token)}")

    # Basic auth
    channel_name = "test-RSC22c7-basic-#{random_id}"
    key = 'appId.keyId:keySecret'
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201, batch_response([success_result(channel_name)]))
    client = rest_client(mock_http, key: key)

    client.batch_publish(channels: [channel_name], messages: [message(name: 'event', data: 'hello')])

    expect(captured_requests.length).to eq(1)
    expect(captured_requests[0].method).to eq('POST')
    expect(captured_requests[0].headers['Authorization']).to eq("Basic #{Base64.strict_encode64(key)}")
  end

  # RSC22d - Idempotent publishing applies RSL1k1

  # UTS: rest/unit/RSC22d/idempotent-ids-generated-0
  it 'RSC22d - Idempotent IDs generated when enabled', deviation: unimplemented do
    channel_name_1 = "test-RSC22d-a-#{random_id}"
    channel_name_2 = "test-RSC22d-b-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201,
                               batch_response([success_result(channel_name_1)], [success_result(channel_name_2)]))
    client = rest_client(mock_http, idempotent_rest_publishing: true, use_binary_protocol: false)

    client.batch_publish([
      { channels: [channel_name_1], messages: [message(name: 'e1', data: 'd1'), message(name: 'e2', data: 'd2')] },
      { channels: [channel_name_2], messages: [message(name: 'e3', data: 'd3'), message(name: 'e4', data: 'd4')] }
    ])

    expect(captured_requests.length).to eq(1)
    specs = JSON.parse(captured_requests[0].body)

    base_ids = specs.map do |spec|
      ids = spec['messages'].map { |msg| msg['id'] }
      # Each message has a unique id
      expect(ids).to all(be_a(String))
      expect(ids.uniq.length).to eq(ids.length)
      # RSL1k1: baseId:serial
      ids.each_with_index do |id, serial|
        base_id, _, suffix = id.rpartition(':')
        expect(base_id).not_to be_empty
        expect(suffix).to eq(serial.to_s)
      end
      ids[0].rpartition(':').first
    end

    # Each BatchPublishSpec gets a separate base ID
    expect(base_ids[0]).not_to eq(base_ids[1])
  end

  # UTS: rest/unit/RSC22d/explicit-ids-preserved-0
  it 'RSC22d - Explicit message IDs preserved', deviation: unimplemented do
    channel_name = "test-RSC22d-explicit-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201, batch_response([success_result(channel_name)]))
    client = rest_client(mock_http, idempotent_rest_publishing: true, use_binary_protocol: false)

    client.batch_publish(
      channels: [channel_name],
      messages: [
        message(name: 'e1', data: 'd1', id: 'explicit-id-1'),
        message(name: 'e2', data: 'd2', id: 'explicit-id-2')
      ]
    )

    expect(captured_requests.length).to eq(1)
    messages = JSON.parse(captured_requests[0].body)['messages']
    expect(messages.map { |msg| msg['id'] }).to eq(['explicit-id-1', 'explicit-id-2'])
  end

  # UTS: rest/unit/RSC22d/ids-not-generated-disabled-0
  it 'RSC22d - Idempotent IDs not generated when disabled', deviation: unimplemented do
    channel_name = "test-RSC22d-disabled-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201, batch_response([success_result(channel_name)]))
    client = rest_client(mock_http, idempotent_rest_publishing: false, use_binary_protocol: false)

    client.batch_publish(
      channels: [channel_name],
      messages: [message(name: 'e1', data: 'd1'), message(name: 'e2', data: 'd2')]
    )

    expect(captured_requests.length).to eq(1)
    messages = JSON.parse(captured_requests[0].body)['messages']
    messages.each do |msg|
      expect(msg).not_to include('id')
    end
  end

  # BSP - BatchPublishSpec Structure

  # UTS: rest/unit/BSP2a/channels-array-strings-0
  it 'BSP2a - channels is array of strings', deviation: unimplemented do
    channel_name_1 = "test-BSP2a-a-#{random_id}"
    channel_name_2 = "test-BSP2a-b-#{random_id}"
    channel_name_3 = "test-BSP2a-c-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201, batch_response([
      success_result(channel_name_1), success_result(channel_name_2), success_result(channel_name_3)
    ]))
    client = rest_client(mock_http, use_binary_protocol: false)

    client.batch_publish(
      channels: [channel_name_1, channel_name_2, channel_name_3],
      messages: [message(name: 'event', data: 'hello')]
    )

    channels = JSON.parse(captured_requests[0].body)['channels']
    expect(channels).to be_a(Array)
    expect(channels).to all(be_a(String))
    expect(channels).to eq([channel_name_1, channel_name_2, channel_name_3])
  end

  # UTS: rest/unit/BSP2b/messages-array-objects-0
  it 'BSP2b - messages is array of Message objects', deviation: unimplemented do
    channel_name = "test-BSP2b-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201, batch_response([success_result(channel_name)]))
    client = rest_client(mock_http, use_binary_protocol: false)

    client.batch_publish(
      channels: [channel_name],
      messages: [
        message(name: 'event1', data: 'data1'),
        message(name: 'event2', data: { 'key' => 'value' })
      ]
    )

    messages = JSON.parse(captured_requests[0].body)['messages']
    expect(messages).to be_a(Array)
    expect(messages.length).to eq(2)
    expect(messages).to all(be_a(Hash))

    # Each message is serialized according to TM* rules
    expect(messages[0]['name']).to eq('event1')
    expect(messages[0]['data']).to eq('data1')
    expect(messages[1]['name']).to eq('event2')
    expect(JSON.parse(messages[1]['data'])).to eq('key' => 'value')
    expect(messages[1]['encoding']).to eq('json')
  end

  # BPR - BatchPublishSuccessResult Structure

  # UTS: rest/unit/BPR2a/success-channel-name-0
  it 'BPR2a - channel field contains channel name', deviation: unimplemented do
    channel_name = "test-BPR2a-#{random_id}"
    mock_http = capturing_mock([], 201,
                               batch_response([{ 'channel' => channel_name, 'messageId' => 'msg123', 'serials' => ['s1'] }]))
    client = rest_client(mock_http)

    result = client.batch_publish(channels: [channel_name], messages: [message(name: 'event', data: 'hello')])

    expect(result.results[0]).to be_a(Ably::Models::BatchPublishSuccessResult)
    expect(result.results[0].channel).to eq(channel_name)
  end

  # UTS: rest/unit/BPR2b/success-message-id-prefix-0
  it 'BPR2b - messageId contains the message ID prefix', deviation: unimplemented do
    channel_name = "test-BPR2b-#{random_id}"
    mock_http = capturing_mock([], 201,
                               batch_response([{ 'channel' => channel_name, 'messageId' => 'unique-id-prefix', 'serials' => ['s1', 's2'] }]))
    client = rest_client(mock_http)

    result = client.batch_publish(
      channels: [channel_name],
      messages: [message(name: 'e1', data: 'd1'), message(name: 'e2', data: 'd2')]
    )

    expect(result.results[0]).to be_a(Ably::Models::BatchPublishSuccessResult)
    expect(result.results[0].message_id).to eq('unique-id-prefix')
  end

  # UTS: rest/unit/BPR2c/serials-array-0
  it 'BPR2c - serials contains array of message serials', deviation: unimplemented do
    channel_name = "test-BPR2c-#{random_id}"
    mock_http = capturing_mock([], 201,
                               batch_response([{ 'channel' => channel_name, 'messageId' => 'msg', 'serials' => ['serial1', 'serial2', 'serial3'] }]))
    client = rest_client(mock_http)
    messages = [message(name: 'e1', data: 'd1'), message(name: 'e2', data: 'd2'), message(name: 'e3', data: 'd3')]

    result = client.batch_publish(channels: [channel_name], messages: messages)

    expect(result.results[0].serials).to eq(['serial1', 'serial2', 'serial3'])
    expect(result.results[0].serials.length).to eq(messages.length)
  end

  # UTS: rest/unit/BPR2c/serials-null-conflated-0
  it 'BPR2c1 - serials may contain null for conflated messages', deviation: unimplemented do
    channel_name = "test-BPR2c1-#{random_id}"
    mock_http = capturing_mock([], 201,
                               batch_response([{ 'channel' => channel_name, 'messageId' => 'msg', 'serials' => ['serial1', nil, 'serial3'] }]))
    client = rest_client(mock_http)

    result = client.batch_publish(
      channels: [channel_name],
      messages: [message(name: 'e1', data: 'd1'), message(name: 'e2', data: 'd2'), message(name: 'e3', data: 'd3')]
    )

    # The nil marks the second message as discarded by conflation
    expect(result.results[0].serials).to eq(['serial1', nil, 'serial3'])
  end

  # BPF - BatchPublishFailureResult Structure

  # UTS: rest/unit/BPF2a/failure-channel-name-0
  it 'BPF2a - channel field contains failed channel name', deviation: unimplemented do
    channel_name = "test-BPF2a-#{random_id}"
    mock_http = capturing_mock([], 201, batch_response([{
      'channel' => channel_name,
      'error' => { 'code' => 40160, 'statusCode' => 401, 'message' => 'Not permitted' }
    }]))
    client = rest_client(mock_http)

    result = client.batch_publish(channels: [channel_name], messages: [message(name: 'event', data: 'hello')])

    expect(result.results[0]).to be_a(Ably::Models::BatchPublishFailureResult)
    expect(result.results[0].channel).to eq(channel_name)
  end

  # UTS: rest/unit/BPF2b/failure-error-info-0
  it 'BPF2b - error contains ErrorInfo for failure reason', deviation: unimplemented do
    channel_name = "test-BPF2b-#{random_id}"
    mock_http = capturing_mock([], 201, batch_response([{
      'channel' => channel_name,
      'error' => {
        'code' => 40160,
        'statusCode' => 401,
        'message' => 'Channel operation not permitted',
        'href' => 'https://help.ably.io/error/40160'
      }
    }]))
    client = rest_client(mock_http)

    result = client.batch_publish(channels: [channel_name], messages: [message(name: 'event', data: 'hello')])

    error = result.results[0].error
    expect(error).to be_a(Ably::Models::ErrorInfo)
    expect(error.code).to eq(40160)
    expect(error.status_code).to eq(401)
    expect(error.message).to include('not permitted')
  end

  # BatchResult - Mixed Success and Failure

  # UTS: rest/unit/RSC22c/partial-success-mixed-results-0
  it 'BatchResult1 - Partial success with mixed results', deviation: unimplemented do
    channel_name_allowed = "test-BatchResult1-allowed-#{random_id}"
    channel_name_restricted = "test-BatchResult1-restricted-#{random_id}"
    mock_http = capturing_mock([], 201, batch_response([
      { 'channel' => channel_name_allowed, 'messageId' => 'msg1', 'serials' => ['s1'] },
      { 'channel' => channel_name_restricted, 'error' => { 'code' => 40160, 'statusCode' => 401, 'message' => 'Not permitted' } }
    ]))
    client = rest_client(mock_http)

    result = client.batch_publish(
      channels: [channel_name_allowed, channel_name_restricted],
      messages: [message(name: 'event', data: 'hello')]
    )

    expect(result.results.length).to eq(2)
    expect(result.results[0]).to be_a(Ably::Models::BatchPublishSuccessResult)
    expect(result.results[0].channel).to eq(channel_name_allowed)
    expect(result.results[1]).to be_a(Ably::Models::BatchPublishFailureResult)
    expect(result.results[1].channel).to eq(channel_name_restricted)
  end

  # UTS: rest/unit/RSC22c/distinguish-success-failure-0
  it 'BatchResult2 - Distinguishing success from failure results', deviation: unimplemented do
    channel_name = "test-BatchResult2-#{random_id}"
    channel_name_failed = "#{channel_name}-failed"
    mock_http = capturing_mock([], 201, batch_response([
      { 'channel' => channel_name, 'messageId' => 'msg1', 'serials' => ['s1'] },
      { 'channel' => channel_name_failed, 'error' => { 'code' => 40160, 'statusCode' => 401, 'message' => 'Not permitted' } }
    ]))
    client = rest_client(mock_http)

    result = client.batch_publish(
      channels: [channel_name, channel_name_failed],
      messages: [message(name: 'event', data: 'hello')]
    )

    kinds = result.results.map do |entry|
      case entry
      when Ably::Models::BatchPublishSuccessResult
        # Success results have messageId and serials fields
        expect(entry.message_id).not_to be_nil
        expect(entry.serials).not_to be_nil
        :success
      when Ably::Models::BatchPublishFailureResult
        # Failure results have error field
        expect(entry.error).to be_a(Ably::Models::ErrorInfo)
        :failure
      end
    end
    expect(kinds).to eq(%i[success failure])
  end

  # Error Handling

  # UTS: rest/unit/RSC22/empty-channels-rejected-0
  it 'RSC22_Error1 - Invalid BatchPublishSpec rejected', deviation: unimplemented do
    mock_http = capturing_mock([], 201, batch_response([]))
    client = rest_client(mock_http)

    expect {
      client.batch_publish(channels: [], messages: [message(name: 'event', data: 'hello')])
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      # NOTE: the specification says only that "the error indicates invalid request";
      # read as a 400.
      expect(error.status).to eq(400)
    }
  end

  # UTS: rest/unit/RSC22/empty-messages-rejected-0
  it 'RSC22_Error2 - Empty messages array rejected', deviation: unimplemented do
    channel_name = "test-RSC22-Error2-#{random_id}"
    mock_http = capturing_mock([], 201, batch_response([success_result(channel_name)]))
    client = rest_client(mock_http)

    expect {
      client.batch_publish(channels: [channel_name], messages: [])
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      # NOTE: the specification says only that "the error indicates invalid request";
      # read as a 400.
      expect(error.status).to eq(400)
    }
  end

  # UTS: rest/unit/RSC22/server-error-propagated-0
  it 'RSC22_Error3 - Server error returns AblyException', deviation: unimplemented do
    channel_name = "test-RSC22-Error3-#{random_id}"
    mock_http = capturing_mock([], 500, {
      'error' => { 'code' => 50000, 'statusCode' => 500, 'message' => 'Internal error' }
    })
    client = rest_client(mock_http)

    expect {
      client.batch_publish(channels: [channel_name], messages: [message(name: 'event', data: 'hello')])
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(50000)
      expect(error.status).to eq(500)
    }
  end

  # UTS: rest/unit/RSC22/auth-error-propagated-0
  it 'RSC22_Error4 - Authentication error returns AblyException', deviation: unimplemented do
    channel_name = "test-RSC22-Error4-#{random_id}"
    mock_http = capturing_mock([], 401, {
      'error' => { 'code' => 40101, 'statusCode' => 401, 'message' => 'Invalid credentials' }
    })
    client = rest_client(mock_http, key: 'invalid.key:secret')

    expect {
      client.batch_publish(channels: [channel_name], messages: [message(name: 'event', data: 'hello')])
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40101)
      expect(error.status).to eq(401)
    }
  end

  # Request Headers

  # UTS: rest/unit/RSC22/standard-headers-included-0
  it 'RSC22_Headers1 - Standard headers included',
     spec_error: 'X-Ably-Version pinned to 2; RSC7e and CSV2b require the protocol version the SDK implements' do
    channel_name = "test-RSC22-Headers1-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201, batch_response([success_result(channel_name)]))
    client = rest_client(mock_http, use_binary_protocol: false)

    client.batch_publish(channels: [channel_name], messages: [message(name: 'event', data: 'hello')])

    request = captured_requests[0]
    expect(request.headers['X-Ably-Version']).to eq('2')
    expect(request.headers['Ably-Agent']).not_to be_nil
    expect(request.headers['Ably-Agent']).not_to be_empty
    expect(request.headers['Content-Type']).to eq('application/json')
  end

  # UTS: rest/unit/RSC22/request-id-included-0
  it 'RSC22_Headers2 - Request ID included when enabled', deviation: unimplemented do
    channel_name = "test-RSC22-Headers2-#{random_id}"
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201, batch_response([success_result(channel_name)]))
    client = rest_client(mock_http, add_request_ids: true)

    client.batch_publish(channels: [channel_name], messages: [message(name: 'event', data: 'hello')])

    expect(captured_requests[0].url.query_params).to include('request_id')
    expect(captured_requests[0].url.query_params['request_id']).not_to be_empty
  end

  # Large Batch Handling

  # UTS: rest/unit/RSC22/multiple-messages-per-channel-0
  it 'RSC22_Batch1 - Multiple messages per channel', deviation: unimplemented do
    channel_name = "test-RSC22-Batch1-#{random_id}"
    serials = (0...100).map { |i| "serial#{i}" }
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201,
                               batch_response([success_result(channel_name, 'msg', serials)]))
    client = rest_client(mock_http, use_binary_protocol: false)
    messages = (0...100).map { |i| message(name: "event#{i}", data: "data#{i}") }

    result = client.batch_publish(channels: [channel_name], messages: messages)

    body = JSON.parse(captured_requests[0].body)
    expect(body['messages'].length).to eq(100)
    expect(body['messages'].map { |msg| msg['name'] }).to eq((0...100).map { |i| "event#{i}" })

    # The mock response confirms all messages were processed
    expect(result.results[0].serials.length).to eq(100)
  end

  # UTS: rest/unit/RSC22/multiple-channels-multiple-messages-0
  it 'RSC22_Batch2 - Multiple channels with multiple messages', deviation: unimplemented do
    channel_name_1 = "test-RSC22-Batch2-a-#{random_id}"
    channel_name_2 = "test-RSC22-Batch2-b-#{random_id}"
    channel_name_3 = "test-RSC22-Batch2-c-#{random_id}"
    serials = ['s1', 's2', 's3']
    captured_requests = []
    mock_http = capturing_mock(captured_requests, 201, batch_response([
      success_result(channel_name_1, 'msg1', serials),
      success_result(channel_name_2, 'msg2', serials),
      success_result(channel_name_3, 'msg3', serials)
    ]))
    client = rest_client(mock_http)

    result = client.batch_publish(
      channels: [channel_name_1, channel_name_2, channel_name_3],
      messages: [message(name: 'msg1', data: 'd1'), message(name: 'msg2', data: 'd2'), message(name: 'msg3', data: 'd3')]
    )

    # All 3 messages are sent for all 3 channels (9 publications)
    body = MessagePack.unpack(captured_requests[0].body)
    expect(body['channels'].length * body['messages'].length).to eq(9)

    # One BatchPublishSuccessResult per channel
    expect(result.results.length).to eq(3)
    expect(result.results).to all(be_a(Ably::Models::BatchPublishSuccessResult))
    expect(result.results.map(&:channel)).to eq([channel_name_1, channel_name_2, channel_name_3])
  end
end
