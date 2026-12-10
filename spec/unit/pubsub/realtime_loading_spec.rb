# encoding: utf-8
require 'spec_helper'
require 'open3'
require 'rbconfig'

# An application that only uses the HTTP client must not load EventMachine and the rest of the
# realtime stack (issue #468). The test suite itself loads everything up front, so each example
# runs a fresh Ruby process to observe what a real application loads.
describe 'Loading the realtime client' do
  load_paths = %w(core/lib server/lib).map { |dir| File.expand_path("../../../#{dir}", __dir__) }

  realtime_features = /eventmachine|statesman|websocket\/driver|em-http|em-socksify|cookiejar|http_parser/

  # Runs the script in a fresh Ruby process and returns the value it reports with
  # `result(...)`. Only that marked stdout line is read, so warnings printed by Ruby or gems
  # (on stderr, or at exit) cannot be mistaken for the result.
  result_marker = 'ABLY_SPEC_RESULT:'
  run_ruby = lambda do |script|
    # bundler/setup resolves the gems from the Gemfile even when rspec was not started with
    # `bundle exec`, in which case the subprocess would not inherit the Bundler environment
    args = load_paths.flat_map { |path| ['-I', path] } + ['-rbundler/setup']
    prelude = "def result(*values) puts '#{result_marker}' + values.join(',') end\n"
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, *args, '-e', prelude + script)
    raise "Ruby subprocess failed:\n#{stdout}\n#{stderr}" unless status.success?
    line = stdout.lines.find { |l| l.start_with?(result_marker) }
    raise "Ruby subprocess reported no result:\n#{stdout}\n#{stderr}" unless line
    line.delete_prefix(result_marker).strip
  end

  it 'is deferred when only the HTTP client is used' do
    result = run_ruby.call(<<~RUBY)
      require 'ably/pubsub/server'
      client = Ably::PubSub::Server.create_http_client(key: 'appid.keyuid:keysecret', log_level: :debug, logger: Logger.new(File::NULL))
      client.logger.debug { 'does not load realtime' }
      Ably::Models::Message.new(name: 'name', data: 'data')
      result(
        Object.autoload?(:EventMachine).nil?,
        Ably::PubSub.realtime_loaded?,
        $LOADED_FEATURES.grep(#{realtime_features.inspect}).size
      )
    RUBY

    expect(result).to eql('false,false,0')
  end

  it 'happens when a realtime client is created, after the HTTP client and models are loaded' do
    result = run_ruby.call(<<~RUBY)
      require 'ably/pubsub/server'
      message = Ably::Models::Message.new(name: 'name', data: 'data')
      client = Ably::PubSub::Server.create_realtime_client(key: 'appid.keyuid:keysecret', auto_connect: false)
      result(
        client.kind_of?(Ably::PubSub::Realtime::Client),
        message.kind_of?(Ably::Modules::SafeDeferrable),
        Ably::Models::PresenceMessage.include?(Ably::Modules::SafeDeferrable),
        Ably::Models::ProtocolMessage.include?(Ably::Modules::SafeDeferrable),
        Ably::Models::PaginatedResult.include?(Ably::Modules::AsyncWrapper)
      )
    RUBY

    expect(result).to eql('true,true,true,true,true')
  end

  it 'happens on first reference to a realtime constant' do
    result = run_ruby.call(<<~RUBY)
      require 'ably/pubsub/server'
      Ably::PubSub::Realtime::Connection::STATE
      result(Ably::PubSub.realtime_loaded?, Object.autoload?(:EventMachine).nil?)
    RUBY

    expect(result).to eql('true,true')
  end

  # The README quick start references EventMachine before anything loads the realtime client.
  it 'lets an application run EventMachine without requiring it, then create a realtime client' do
    result = run_ruby.call(<<~RUBY)
      require 'ably/pubsub/server'
      created = nil
      EventMachine.run do
        created = Ably::PubSub::Server.create_realtime_client(key: 'appid.keyuid:keysecret', auto_connect: false)
        EM.next_tick { EventMachine.stop }
      end
      result(created.kind_of?(Ably::PubSub::Realtime::Client), EM.equal?(EventMachine))
    RUBY

    expect(result).to eql('true,true')
  end

  it 'happens when HTTP pagination is used with async_blocking_operations' do
    result = run_ruby.call(<<~RUBY)
      require 'ably/pubsub/server'
      require 'webmock'
      include WebMock::API
      WebMock.enable!

      page_headers = ->(next_link) do
        headers = { 'Content-Type' => 'application/json' }
        headers['Link'] = "<./messages?page=2>; rel=\\"next\\"" if next_link
        headers
      end
      # The later, more specific stub takes precedence for the second page
      stub_request(:get, %r{/channels/example/messages}).
        to_return(status: 200, body: '[{"name":"one"}]', headers: page_headers.(true))
      stub_request(:get, %r{/channels/example/messages\\?page=2}).
        to_return(status: 200, body: '[{"name":"two"}]', headers: page_headers.(false))

      client = Ably::PubSub::Server.create_http_client(key: 'appid.keyuid:keysecret', use_binary_protocol: false)
      page = client.channel('example').history(async_blocking_operations: true)
      loaded_before = Ably::PubSub.realtime_loaded?

      names = []
      EventMachine.run do
        page.next.callback do |next_page|
          names = next_page.items.map(&:name)
          EventMachine.stop
        end.errback do |error|
          names = ["error: \#{error}"]
          EventMachine.stop
        end
      end

      result(loaded_before, Ably::PubSub.realtime_loaded?, *names)
    RUBY

    expect(result).to eql('false,true,two')
  end
end
