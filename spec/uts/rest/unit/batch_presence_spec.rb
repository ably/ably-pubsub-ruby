# frozen_string_literal: true

# Derived from uts/rest/unit/batch_presence.md in ably/specification.
#
# Spec points: RSC24, BAR2, BGR2, BGR2b1, BGR2b2, BGF2
#
# ably-ruby has no batch presence API. Every test is written against the API the
# specification describes, rendered idiomatically: +Client#batch_presence(channels)+
# returning an +Ably::Models::BatchResult+ (+success_count+, +failure_count+, +results+),
# whose results are +Ably::Models::BatchPresenceSuccessResult+ (+channel+, +presence+) or
# +Ably::Models::BatchPresenceFailureResult+ (+channel+, +error+). Each is gated as a
# deviation; see spec/uts/deviations.md.
#
# The specification's mocks are written as +MockHTTP(onRequest: ... RETURN HttpResponse(...))+
# passed as +httpClient+; they are rendered with the suite's MockHttpClient, whose
# connection attempts succeed.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/batch_presence' do
  unimplemented = 'batch_presence (RSC24) is not implemented'

  # The specification's MockHTTP: appends each request to +captured_requests+ (when given)
  # and answers it with +status+ and +body+.
  def batch_mock(status, body, captured_requests = [])
    UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(status, body)
      end
    )
  end

  # RSC24 - batchPresence sends GET to /presence

  # UTS: rest/unit/RSC24/get-presence-channels-param-0
  it 'RSC24_1 - Sends GET request to /presence with channels query param', deviation: unimplemented do
    captured_requests = []
    mock_http = batch_mock(200, {
      'successCount' => 2,
      'failureCount' => 0,
      'results' => [
        { 'channel' => 'channel-a', 'presence' => [] },
        { 'channel' => 'channel-b', 'presence' => [] }
      ]
    }, captured_requests)
    client = rest_client(mock_http, key: 'fake.key:secret')

    client.batch_presence(['channel-a', 'channel-b'])

    expect(captured_requests.length).to eq(1)
    expect(captured_requests[0].method).to eq('GET')
    expect(captured_requests[0].url.path).to eq('/presence')
    expect(captured_requests[0].url.query_params['channels']).to eq('channel-a,channel-b')
  end

  # UTS: rest/unit/RSC24/single-channel-param-0
  it 'RSC24_2 - Single channel sends GET with single channel name', deviation: unimplemented do
    captured_requests = []
    mock_http = batch_mock(200, {
      'successCount' => 1,
      'failureCount' => 0,
      'results' => [
        { 'channel' => 'my-channel', 'presence' => [] }
      ]
    }, captured_requests)
    client = rest_client(mock_http, key: 'fake.key:secret')

    client.batch_presence(['my-channel'])

    expect(captured_requests[0].url.query_params['channels']).to eq('my-channel')
  end

  # UTS: rest/unit/RSC24/special-chars-comma-joined-0
  it 'RSC24_3 - Channel names with special characters are comma-joined', deviation: unimplemented do
    captured_requests = []
    mock_http = batch_mock(200, {
      'successCount' => 2,
      'failureCount' => 0,
      'results' => [
        { 'channel' => 'foo:bar', 'presence' => [] },
        { 'channel' => 'baz/qux', 'presence' => [] }
      ]
    }, captured_requests)
    client = rest_client(mock_http, key: 'fake.key:secret')

    client.batch_presence(['foo:bar', 'baz/qux'])

    expect(captured_requests[0].url.query_params['channels']).to eq('foo:bar,baz/qux')
  end

  # BAR2 - BatchPresenceResponse structure

  # UTS: rest/unit/BAR2/mixed-success-failure-counts-0
  it 'BAR2_1 - successCount and failureCount from mixed response', deviation: unimplemented do
    mock_http = batch_mock(200, {
      'successCount' => 3,
      'failureCount' => 1,
      'results' => [
        { 'channel' => 'ch-1', 'presence' => [] },
        { 'channel' => 'ch-2', 'presence' => [] },
        { 'channel' => 'ch-3', 'presence' => [] },
        { 'channel' => 'ch-4', 'error' => { 'code' => 40160, 'statusCode' => 401, 'message' => 'Not permitted' } }
      ]
    })
    client = rest_client(mock_http, key: 'fake.key:secret')

    result = client.batch_presence(['ch-1', 'ch-2', 'ch-3', 'ch-4'])

    expect(result.success_count).to eq(3)
    expect(result.failure_count).to eq(1)
    expect(result.results.length).to eq(4)
  end

  # UTS: rest/unit/BAR2/all-success-counts-0
  it 'BAR2_2 - All success', deviation: unimplemented do
    mock_http = batch_mock(200, {
      'successCount' => 2,
      'failureCount' => 0,
      'results' => [
        { 'channel' => 'ch-a', 'presence' => [] },
        { 'channel' => 'ch-b', 'presence' => [] }
      ]
    })
    client = rest_client(mock_http, key: 'fake.key:secret')

    result = client.batch_presence(['ch-a', 'ch-b'])

    expect(result.success_count).to eq(2)
    expect(result.failure_count).to eq(0)
    expect(result.results.length).to eq(2)
  end

  # UTS: rest/unit/BAR2/all-failure-counts-0
  it 'BAR2_3 - All failure', deviation: unimplemented do
    mock_http = batch_mock(200, {
      'successCount' => 0,
      'failureCount' => 2,
      'results' => [
        { 'channel' => 'ch-a', 'error' => { 'code' => 40160, 'statusCode' => 401, 'message' => 'Not permitted' } },
        { 'channel' => 'ch-b', 'error' => { 'code' => 40160, 'statusCode' => 401, 'message' => 'Not permitted' } }
      ]
    })
    client = rest_client(mock_http, key: 'fake.key:secret')

    result = client.batch_presence(['ch-a', 'ch-b'])

    expect(result.success_count).to eq(0)
    expect(result.failure_count).to eq(2)
    expect(result.results.length).to eq(2)
  end

  # BGR2 - BatchPresenceSuccessResult structure

  # UTS: rest/unit/BGR2/success-with-members-0
  it 'BGR2_1 - Success result with members present', deviation: unimplemented do
    mock_http = batch_mock(200, {
      'successCount' => 1,
      'failureCount' => 0,
      'results' => [
        {
          'channel' => 'my-channel',
          'presence' => [
            {
              'clientId' => 'client-1',
              'action' => 1,
              'connectionId' => 'conn-abc',
              'id' => 'conn-abc:0:0',
              'timestamp' => 1700000000000,
              'data' => 'hello'
            },
            {
              'clientId' => 'client-2',
              'action' => 1,
              'connectionId' => 'conn-def',
              'id' => 'conn-def:0:0',
              'timestamp' => 1700000000000,
              'data' => { 'key' => 'value' }
            }
          ]
        }
      ]
    })
    client = rest_client(mock_http, key: 'fake.key:secret')

    result = client.batch_presence(['my-channel'])

    expect(result.results.length).to eq(1)

    success = result.results[0]
    expect(success).to be_a(Ably::Models::BatchPresenceSuccessResult)
    expect(success.channel).to eq('my-channel')
    expect(success.presence.length).to eq(2)

    expect(success.presence[0].client_id).to eq('client-1')
    expect(success.presence[0].action).to eq(Ably::Models::PresenceMessage::ACTION.Present)
    expect(success.presence[0].connection_id).to eq('conn-abc')
    expect(success.presence[0].data).to eq('hello')

    expect(success.presence[1].client_id).to eq('client-2')
    expect(success.presence[1].data).to be_a(Hash)
    expect(success.presence[1].data['key']).to eq('value')
  end

  # UTS: rest/unit/BGR2/success-empty-presence-0
  it 'BGR2_2 - Success result with empty presence (no members)', deviation: unimplemented do
    mock_http = batch_mock(200, {
      'successCount' => 1,
      'failureCount' => 0,
      'results' => [
        { 'channel' => 'empty-channel', 'presence' => [] }
      ]
    })
    client = rest_client(mock_http, key: 'fake.key:secret')

    result = client.batch_presence(['empty-channel'])

    success = result.results[0]
    expect(success).to be_a(Ably::Models::BatchPresenceSuccessResult)
    expect(success.channel).to eq('empty-channel')
    expect(success.presence.length).to eq(0)
  end

  # UTS: rest/unit/BGR2b1/absent-presence-empty-array-0
  it 'BGR2_3 - Absent presence key defaults to an empty array', deviation: unimplemented do
    # The server omits the presence key for a channel with no members.
    mock_http = batch_mock(200, {
      'successCount' => 2,
      'failureCount' => 0,
      'results' => [
        { 'channel' => 'empty-channel' },
        {
          'channel' => 'populated-channel',
          'presence' => [
            {
              'clientId' => 'client-1',
              'action' => 1,
              'connectionId' => 'conn-abc',
              'id' => 'conn-abc:0:0',
              'timestamp' => 1700000000000,
              'data' => 'hello'
            }
          ]
        }
      ]
    })
    client = rest_client(mock_http, key: 'fake.key:secret')

    result = client.batch_presence(['empty-channel', 'populated-channel'])

    expect(result.results.length).to eq(2)

    # No error attribute, so a success result (BGR2b2) even without presence
    empty = result.results[0]
    expect(empty).to be_a(Ably::Models::BatchPresenceSuccessResult)
    expect(empty.channel).to eq('empty-channel')

    # The absent key is an empty array, not nil (BGR2b1)
    expect(empty.presence).to be_a(Array)
    expect(empty.presence.length).to eq(0)

    # A result that does carry presence is unaffected
    populated = result.results[1]
    expect(populated).to be_a(Ably::Models::BatchPresenceSuccessResult)
    expect(populated.presence.length).to eq(1)
    expect(populated.presence[0].client_id).to eq('client-1')
  end

  # BGF2 - BatchPresenceFailureResult structure

  # UTS: rest/unit/BGF2/failure-error-details-0
  it 'BGF2_1 - Failure result with error details', deviation: unimplemented do
    mock_http = batch_mock(200, {
      'successCount' => 0,
      'failureCount' => 1,
      'results' => [
        {
          'channel' => 'restricted-channel',
          'error' => {
            'code' => 40160,
            'statusCode' => 401,
            'message' => 'Channel operation not permitted'
          }
        }
      ]
    })
    client = rest_client(mock_http, key: 'fake.key:secret')

    result = client.batch_presence(['restricted-channel'])

    expect(result.results.length).to eq(1)

    failure = result.results[0]
    expect(failure).to be_a(Ably::Models::BatchPresenceFailureResult)
    expect(failure.channel).to eq('restricted-channel')
    expect(failure.error).to be_a(Ably::Models::ErrorInfo)
    expect(failure.error.code).to eq(40160)
    expect(failure.error.status_code).to eq(401)
    expect(failure.error.message).to include('not permitted')
  end

  # Mixed results

  # UTS: rest/unit/RSC24/mixed-success-failure-results-0
  it 'RSC24_Mixed_1 - Mixed success and failure results', deviation: unimplemented do
    mock_http = batch_mock(200, {
      'successCount' => 1,
      'failureCount' => 1,
      'results' => [
        {
          'channel' => 'allowed-channel',
          'presence' => [
            {
              'clientId' => 'user-1',
              'action' => 1,
              'connectionId' => 'conn-1',
              'id' => 'conn-1:0:0',
              'timestamp' => 1700000000000
            }
          ]
        },
        {
          'channel' => 'restricted-channel',
          'error' => {
            'code' => 40160,
            'statusCode' => 401,
            'message' => 'Not permitted'
          }
        }
      ]
    })
    client = rest_client(mock_http, key: 'fake.key:secret')

    result = client.batch_presence(['allowed-channel', 'restricted-channel'])

    expect(result.success_count).to eq(1)
    expect(result.failure_count).to eq(1)
    expect(result.results.length).to eq(2)

    expect(result.results[0]).to be_a(Ably::Models::BatchPresenceSuccessResult)
    expect(result.results[0].channel).to eq('allowed-channel')
    expect(result.results[0].presence.length).to eq(1)
    expect(result.results[0].presence[0].client_id).to eq('user-1')

    expect(result.results[1]).to be_a(Ably::Models::BatchPresenceFailureResult)
    expect(result.results[1].channel).to eq('restricted-channel')
    expect(result.results[1].error.code).to eq(40160)
  end

  # Error handling

  # UTS: rest/unit/RSC24/server-error-propagated-0
  it 'RSC24_Error_1 - Server error is propagated as an error', deviation: unimplemented do
    mock_http = batch_mock(500, {
      'error' => { 'code' => 50000, 'statusCode' => 500, 'message' => 'Internal error' }
    })
    client = rest_client(mock_http, key: 'fake.key:secret')

    expect { client.batch_presence(['any-channel']) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(50000)
      expect(error.status).to eq(500)
    }
  end

  # UTS: rest/unit/RSC24/auth-error-propagated-0
  it 'RSC24_Error_2 - Authentication error is propagated as an error', deviation: unimplemented do
    mock_http = batch_mock(401, {
      'error' => { 'code' => 40101, 'statusCode' => 401, 'message' => 'Invalid credentials' }
    })
    client = rest_client(mock_http, key: 'fake.key:secret')

    expect { client.batch_presence(['any-channel']) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40101)
      expect(error.status).to eq(401)
    }
  end

  # Request authentication

  # UTS: rest/unit/RSC24/uses-configured-auth-0
  it 'RSC24_Auth_1 - Request uses configured authentication', deviation: unimplemented do
    captured_requests = []
    mock_http = batch_mock(200, {
      'successCount' => 1,
      'failureCount' => 0,
      'results' => [
        { 'channel' => 'ch', 'presence' => [] }
      ]
    }, captured_requests)

    # Basic auth
    client = rest_client(mock_http, key: 'fake.key:secret')
    client.batch_presence(['ch'])

    expect(captured_requests[0].headers['Authorization']).to start_with('Basic ')
  end
end
