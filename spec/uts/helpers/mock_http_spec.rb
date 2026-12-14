# frozen_string_literal: true

# Tests of the harness itself, not derived from a specification.

require 'uts/uts_helper'

RSpec.describe UTS::MockHttpClient do
  def succeed_connections
    ->(conn) { conn.respond_with_success }
  end

  it 'serves a request from the handler and records it' do
    mock_http = described_class.new(
      on_connection_attempt: succeed_connections,
      on_request: ->(req) { req.respond_with(200, [1000]) }
    )
    client = rest_client(mock_http)

    expect(client.time).to eq(Time.at(1))
    expect(mock_http.connection_attempts.map(&:host)).to eq(['main.realtime.ably.net'])
    expect(mock_http.connection_attempts.first.tls).to be(true)
    expect(mock_http.captured_requests.map(&:path)).to eq(['/time'])
  end

  it 'records headers case-insensitively and the query string as a Hash' do
    captured = nil
    mock_http = described_class.new(
      on_connection_attempt: succeed_connections,
      on_request: lambda do |req|
        captured = req
        req.respond_with(200, [])
      end
    )
    rest_client(mock_http).channels.get('a').history(limit: 5, direction: 'forwards')

    expect(captured.headers['authorization']).to start_with('Basic ')
    expect(captured.headers).to include('X-ABLY-VERSION')
    expect(captured.url.query_params).to include('limit' => '5', 'direction' => 'forwards')
  end

  it 'encodes a Hash or Array body the way the request asked for' do
    captured = nil
    mock_http = described_class.new(
      on_connection_attempt: succeed_connections,
      on_request: lambda do |req|
        captured = req
        req.respond_with(200, [{ 'id' => 'x', 'name' => 'n', 'data' => 'd' }])
      end
    )
    page = rest_client(mock_http, use_binary_protocol: true).channels.get('a').history

    expect(captured.headers['Accept']).to eq('application/x-msgpack')
    expect(page.items.first.data).to eq('d')
  end

  it 'serves the await pattern for a request made in the background' do
    mock_http = described_class.new
    client = rest_client(mock_http)

    future = in_background { client.time }

    mock_http.await_connection_attempt.respond_with_success
    request = mock_http.await_request
    expect(request.headers['X-Ably-Version']).not_to be_nil
    request.respond_with(200, [2000])

    expect(future.value).to eq(Time.at(2))
  end

  it 'raises when nothing arrives to await' do
    mock_http = described_class.new

    expect { mock_http.await_request(timeout: 0.05) }.to raise_error(/no request arrived/)
  end

  {
    respond_with_refused: Faraday::ConnectionFailed,
    respond_with_dns_error: Faraday::ConnectionFailed,
    respond_with_timeout: Faraday::TimeoutError
  }.each do |response, faraday_error|
    it "fails a connection with #{faraday_error} on #{response}, recording no request" do
      seen = []
      adapter = described_class::Adapter.new(->(env) { env }, described_class.new(
        on_connection_attempt: ->(conn) { conn.public_send(response) },
        on_request: ->(req) { seen << req }
      ))
      env = Faraday::Env.from(method: :get, url: URI('https://example.com/time'), request_headers: {},
                              request: Faraday::RequestOptions.new)

      expect { adapter.call(env) }.to raise_error(faraday_error)
      expect(seen).to be_empty
    end
  end

  it 'times a delayed response out at once when the delay exceeds the request timeout' do
    mock_http = described_class.new(
      on_connection_attempt: succeed_connections,
      on_request: ->(req) { req.respond_with_delay(5000, 200, [1000]) }
    )
    client = rest_client(mock_http, http_request_timeout: 1, fallback_hosts: [])

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect { client.time }.to raise_error(Ably::Exceptions::ConnectionTimeout)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 1
  end

  it 'serves authUrl requests too' do
    mock_http = described_class.new(
      on_connection_attempt: succeed_connections,
      on_request: lambda do |req|
        if req.url.host == 'auth.example.com'
          req.respond_with(200, 'a-token-string', 'Content-Type' => 'text/plain')
        else
          req.respond_with(200, [])
        end
      end
    )
    rest_client(mock_http, auth_url: 'https://auth.example.com/token').channels.get('a').history

    expect(mock_http.captured_requests.map { |req| req.url.host }).to eq(['auth.example.com', 'main.realtime.ably.net'])
    expect(mock_http.captured_requests.last.headers['Authorization']).to eq("Bearer #{Base64.strict_encode64('a-token-string')}")
  end
end

RSpec.describe UTS::FakeClock do
  it 'moves Time.now forward by what it is advanced' do
    enable_fake_timers
    before = Time.now

    advance_time(60_000)

    expect(Time.now - before).to be_within(1).of(60)
  end
end
