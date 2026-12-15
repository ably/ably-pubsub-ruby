# frozen_string_literal: true

# Derived from uts/rest/unit/types/options_types.md in ably/specification.
#
# Spec points: TO1, TO2, TO3, AO1, AO2
#
# ably-ruby has no ClientOptions or AuthOptions type: options are a Hash with snake_case
# keys, given to the client's constructor, which resolves them. So ClientOptions(...) is
# rendered as a client built from those options, and options.x as the resolved value the
# client exposes: #endpoint, #use_tls?, #protocol_binary?, #http_defaults,
# #idempotent_rest_publishing, #add_request_ids and #max_message_size, and for the auth
# options Auth#options, Auth#key, Auth#client_id and Auth#token_params. No request is made,
# so the mock only lets connections succeed.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/types/options_types' do
  def mock_http
    UTS::MockHttpClient.new(on_connection_attempt: ->(conn) { conn.respond_with_success })
  end

  # UTS: rest/unit/TO3/client-options-attributes-0
  it 'TO3 - ClientOptions attributes' do
    # Defaults
    options = rest_client(mock_http)

    # DEVIATION: see deviations.md. ably-ruby keeps no resolved value for an option that
    # was not given: authMethod (spec "GET") is applied as :get where the authUrl request
    # is made, queryTime (spec false) and addRequestIds (spec false) stay nil.
    expect(options.auth.options[:auth_method]).to be_nil
    expect(options.use_tls?).to eq(true)
    # DEVIATION: see deviations.md. ably-ruby's timing options are in seconds, so
    # httpRequestTimeout's 10000 ms default reads back as 10.
    expect(options.http_defaults[:request_timeout]).to eq(10)
    expect(options.http_defaults[:max_retry_count]).to eq(3)
    expect(options.protocol_binary?).to eq(true)
    expect(options.idempotent_rest_publishing).to eq(true)
    expect(options.add_request_ids).to be_nil
    expect(options.auth.options[:query_time]).to be_nil
    expect(options.max_message_size).to eq(65536)

    # Setting values
    options = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      client_id: 'my-client',
      endpoint: 'test',
      tls: false,
      # The specification's httpRequestTimeout: 30000, in seconds
      http_request_timeout: 30,
      use_binary_protocol: false,
      idempotent_rest_publishing: false,
      add_request_ids: true
    )

    expect(options.auth.key).to eq('appId.keyId:keySecret')
    expect(options.auth.client_id).to eq('my-client')
    expect(options.endpoint).to eq('test')
    expect(options.use_tls?).to eq(false)
    expect(options.http_defaults[:request_timeout]).to eq(30)
    expect(options.protocol_binary?).to eq(false)
    expect(options.idempotent_rest_publishing).to eq(false)
    expect(options.add_request_ids).to eq(true)
  end

  # UTS: rest/unit/TO3/client-options-custom-hosts-1
  it 'TO3 - ClientOptions with custom hosts' do
    # DEVIATION: see deviations.md. ably-ruby has no restHost option (TO3k2 is optional and
    # deprecated); endpoint given as a hostname (REC1b2) names the same host.
    options = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      endpoint: 'custom.ably.example.com',
      fallback_hosts: ['fallback1.example.com', 'fallback2.example.com']
    )

    expect(options.primary_domain).to eq('custom.ably.example.com')
    expect(options.fallback_hosts).to eq(['fallback1.example.com', 'fallback2.example.com'])
  end

  # UTS: rest/unit/TO3/client-options-auth-url-2
  it 'TO3 - ClientOptions with auth URL' do
    options = rest_client(
      mock_http,
      auth_url: 'https://auth.example.com/token',
      # ably-ruby's auth_method is :get or :post
      auth_method: :post,
      auth_headers: { 'X-API-Key' => 'secret' },
      auth_params: { 'scope' => 'full' }
    )

    expect(options.auth.options[:auth_url]).to eq('https://auth.example.com/token')
    expect(options.auth.options[:auth_method]).to eq(:post)
    expect(options.auth.options[:auth_headers]['X-API-Key']).to eq('secret')
    expect(options.auth.options[:auth_params]['scope']).to eq('full')
  end

  # UTS: rest/unit/TO3/client-options-default-token-params-3
  it 'TO3 - ClientOptions with defaultTokenParams' do
    # TokenParams are a Hash in ably-ruby
    options = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      default_token_params: {
        ttl: 7200000,
        client_id: 'default-client',
        capability: '{"*":["subscribe"]}'
      }
    )

    expect(options.auth.token_params[:ttl]).to eq(7200000)
    expect(options.auth.token_params[:client_id]).to eq('default-client')
    expect(options.auth.token_params[:capability]).to eq('{"*":["subscribe"]}')
  end

  # UTS: rest/unit/AO2/auth-options-attributes-0
  it 'AO2 - AuthOptions attributes' do
    client = rest_client(
      mock_http,
      auth_url: 'https://auth.example.com/token',
      auth_method: :post,
      auth_headers: { 'Authorization' => 'Bearer api-key' },
      auth_params: { 'user' => 'test' },
      query_time: true
    )
    auth_options = client.auth.options

    expect(auth_options[:auth_url]).to eq('https://auth.example.com/token')
    expect(auth_options[:auth_method]).to eq(:post)
    expect(auth_options[:auth_headers]['Authorization']).to eq('Bearer api-key')
    expect(auth_options[:auth_params]['user']).to eq('test')
    expect(auth_options[:query_time]).to eq(true)
  end

  # UTS: rest/unit/AO/auth-options-with-callback-0
  it 'AO - AuthOptions with authCallback' do
    callback_called = false

    test_callback = lambda do |_params|
      callback_called = true
      Ably::Models::TokenDetails.new(token: 'callback-token', expires: (Time.now.to_f * 1000).round + 3600000)
    end

    client = rest_client(mock_http, auth_callback: test_callback)
    auth_options = client.auth.options

    # Verify callback is stored and callable
    result = auth_options[:auth_callback].call({})
    expect(callback_called).to eq(true)
    expect(result.token).to eq('callback-token')
  end

  # UTS: rest/unit/TO/endpoint-affects-host-0
  it 'TO - Endpoint affects host selection' do
    [nil, 'test', 'custom-env'].each do |endpoint|
      options = if endpoint.nil?
        rest_client(mock_http, key: 'appId.keyId:keySecret')
      else
        rest_client(mock_http, key: 'appId.keyId:keySecret', endpoint: endpoint)
      end

      if endpoint.nil?
        # DEVIATION: see deviations.md. With no endpoint given, ably-ruby resolves the
        # default eagerly to the production routing policy id "main" (REC1a).
        expect(options.endpoint).to eq('main')
      else
        expect(options.endpoint).to eq(endpoint)
      end
    end
  end

  # UTS: rest/unit/TO/conflicting-options-validation-1
  it 'TO - Conflicting options validation' do
    # Case 1 - key + authCallback is valid
    expect {
      rest_client(mock_http, key: 'appId.keyId:keySecret', auth_callback: ->(_params) { 'token' })
    }.not_to raise_error

    # Case 2 - Conflicting hosts
    # DEVIATION: see deviations.md. ably-ruby has no restHost option (TO3k2), and REC1b1's
    # check applies only to libraries that support it; rest_host is an unknown option, so
    # it is ignored and endpoint governs.
    options = rest_client(
      mock_http,
      key: 'appId.keyId:keySecret',
      rest_host: 'custom.host.com',
      endpoint: 'test'
    )
    expect(options.primary_domain).to eq('test.realtime.ably.net')

    # Case 3 - No auth
    # DEVIATION: see deviations.md. A client with no means to authenticate raises an
    # ArgumentError, not an Ably exception.
    expect { rest_client(mock_http, key: nil) }.to raise_error(ArgumentError) { |error|
      expect(
        error.message.include?('auth') || error.message.include?('key') || error.message.include?('token')
      ).to be(true)
    }
  end
end
