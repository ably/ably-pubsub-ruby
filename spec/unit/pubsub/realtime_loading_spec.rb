# encoding: utf-8
require 'spec_helper'
require 'open3'
require 'rbconfig'

# An application that only uses the HTTP client must not load the realtime client and its
# websocket transport (issue #468). The test suite itself loads everything up front, so each
# example runs a fresh Ruby process to observe what a real application loads.
describe 'Loading the realtime client' do
  load_paths = %w(core/lib server/lib).map { |dir| File.expand_path("../../../#{dir}", __dir__) }

  realtime_features = %r{ably/pubsub/realtime|websocket/driver}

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
        Ably::PubSub.realtime_loaded?,
        $LOADED_FEATURES.grep(#{realtime_features.inspect}).size
      )
    RUBY

    expect(result).to eql('false,0')
  end

  it 'happens when a realtime client is created, after the HTTP client and models are loaded' do
    result = run_ruby.call(<<~RUBY)
      require 'ably/pubsub/server'
      Ably::Models::Message.new(name: 'name', data: 'data')
      loaded_before = Ably::PubSub.realtime_loaded?
      client = Ably::PubSub::Server.create_realtime_client(key: 'appid.keyuid:keysecret', auto_connect: false)
      result(loaded_before, client.kind_of?(Ably::PubSub::Realtime::Client), Ably::PubSub.realtime_loaded?)
    RUBY

    expect(result).to eql('false,true,true')
  end

  it 'happens on first reference to a realtime constant' do
    result = run_ruby.call(<<~RUBY)
      require 'ably/pubsub/server'
      Ably::PubSub::Realtime::Connection::STATE
      result(Ably::PubSub.realtime_loaded?)
    RUBY

    expect(result).to eql('true')
  end
end
