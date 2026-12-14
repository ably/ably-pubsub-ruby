# frozen_string_literal: true

# Derived from uts/rest/unit/logging.md in ably/specification.
#
# Spec points: RSC2, RSC3, RSC4, TO3b, TO3c
#
# ably-ruby's logHandler (TO3c, RSC4) is the :logger client option: an object with the
# Ruby Logger interface, whose level the library sets from :log_level. The specification's
# LogHandler(level, message, context) is rendered as a ::Logger whose formatter records
# each event. The Ruby Logger interface carries a message and no context map, so every
# recorded context is empty. Ruby has no verbose level; debug is its most verbose.

require 'logger'
require 'stringio'
require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/logging' do
  # The specification's logHandler: a Ruby Logger that appends
  # { level:, message:, context: } to +captured_logs+ for every event it lets through.
  def capturing_logger(captured_logs)
    ::Logger.new(StringIO.new).tap do |logger|
      logger.formatter = lambda do |severity, _time, _progname, message|
        captured_logs << { level: severity.downcase.to_sym, message: message.to_s, context: {} }
        ''
      end
    end
  end

  # UTS: rest/unit/RSC2/default-log-level-warn-0
  it 'RSC2 - default log level is warn' do
    captured_logs = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, [1704067200000]) }
    )
    client = rest_client(mock_http, key: 'app.key:secret', logger: capturing_logger(captured_logs))

    client.time

    expect(captured_logs.map { |log| log[:level] }).to all(satisfy { |level| %i[error warn].include?(level) })
  end

  # UTS: rest/unit/TO3b/log-level-changeable-0
  it 'TO3b - log level can be changed',
     deviation: 'nothing is logged at info for a request, and the request log is not an "HTTP request" message' do
    captured_logs = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, [1704067200000]) }
    )
    client = rest_client(mock_http, key: 'app.key:secret', log_level: :debug, logger: capturing_logger(captured_logs))

    client.time

    info_logs = captured_logs.select { |l| l[:level] == :info }
    expect(info_logs.length).to be > 0

    expect(captured_logs.any? { |log| log[:level] == :info }).to be(true)

    debug_logs = captured_logs.select { |l| l[:level] == :debug }
    expect(debug_logs.any? { |log| log[:message].include?('HTTP request') }).to be(true)
  end

  # UTS: rest/unit/TO3c/custom-handler-structured-events-0
  it 'TO3c - custom log handler receives structured events',
     deviation: 'log events carry no structured context, and nothing is logged at info for a request' do
    captured_logs = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, [1704067200000]) }
    )
    handler = capturing_logger(captured_logs)
    client = rest_client(mock_http, key: 'app.key:secret', log_level: :info, logger: handler)

    client.time

    expect(captured_logs.length).to be > 0

    expect(captured_logs.any? { |log| !log[:context].empty? }).to be(true)
  end

  # UTS: rest/unit/TO3c2/context-contains-expected-keys-0
  it 'TO3c2 - structured context contains expected keys',
     deviation: 'log events carry no structured context, and the request log is not an "HTTP request" message' do
    captured_logs = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, [1704067200000]) }
    )
    client = rest_client(mock_http, key: 'app.key:secret', log_level: :debug, logger: capturing_logger(captured_logs))

    client.time

    http_logs = captured_logs.select { |l| l[:message].include?('HTTP request') && l[:level] == :debug }
    expect(http_logs.length).to be >= 1
    expect(http_logs[0][:context]).to include('method')
    expect(http_logs[0][:context]).to include('host')
    expect(http_logs[0][:context]).to include('path')
  end

  # UTS: rest/unit/RSC2b/log-level-none-suppresses-all-0
  it 'RSC2b - LogLevel.none produces no log events' do
    captured_logs = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, [1704067200000]) }
    )
    client = rest_client(mock_http, key: 'app.key:secret', log_level: :none, logger: capturing_logger(captured_logs))

    client.time

    expect(captured_logs.length).to eq(0)
  end
end
