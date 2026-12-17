# frozen_string_literal: true

# RSA1, RSC18: a realtime client never sends its API key over a connection without TLS.
# Independent of spec/spec_helper.rb.

require 'ably'
require 'ably/pubsub/server'

describe 'A realtime client without TLS' do
  # A transport factory that records each URL it is asked to open and never connects.
  let(:opened_urls) { [] }
  let(:transport_factory) do
    urls = opened_urls
    Object.new.tap do |factory|
      factory.define_singleton_method(:connect) do |url, _listener|
        urls << url
        raise 'no transport in this test'
      end
    end
  end

  let(:client) do
    Ably::PubSub::Server.create_realtime_client(
      { endpoint: 'localhost', port: 1234, tls: false, auto_connect: false, log_level: :none,
        transport_factory: transport_factory }.merge(credentials)
    )
  end

  after { client.close(timeout: 5) unless client.connection.state == :failed }

  context 'with an API key' do
    let(:credentials) { { key: 'app.key:secret' } }

    it 'fails the connection with 40103 and opens no transport' do
      expect { client.connect(timeout: 5) }.to raise_error(Ably::Exceptions::ConnectionFailed) { |error|
        expect(error.code).to eq(40103)
        expect(error.status).to eq(401)
      }
      expect(client.connection.state).to eq(:failed)
      expect(client.connection.error_reason.code).to eq(40103)
      expect(client.connection.error_reason.status_code).to eq(401)
      expect(opened_urls).to be_empty
    end
  end

  context 'with a token' do
    let(:credentials) { { token: 'a.token' } }

    it 'opens a ws:// transport carrying the token' do
      client.connection.connect_in_background
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
      sleep 0.01 while opened_urls.empty? && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline

      expect(opened_urls.first).to start_with('ws://localhost:1234/')
      expect(opened_urls.first).to include('accessToken=a.token')
      expect(opened_urls.first).not_to include('key=')
    end
  end
end
