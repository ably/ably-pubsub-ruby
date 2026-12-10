require 'addressable/uri'

require 'ably/version'
require 'ably/agent'

# EventMachine is loaded only when it is first referenced. Applications create the realtime
# client inside `EventMachine.run`, which references EventMachine before anything loads the
# realtime client, so it must resolve without an explicit `require 'eventmachine'`, as it did
# when it was loaded eagerly. eventmachine.rb defines both constants.
Object.autoload(:EventMachine, 'eventmachine') unless defined?(::EventMachine)
Object.autoload(:EM, 'eventmachine') unless defined?(::EM)

# Support files that depend on EventMachine or Statesman. Only the realtime client uses them,
# so ably/pubsub/realtime requires them instead: an application using only the HTTP client
# never loads EventMachine.
realtime_support_files = %w(
  modules/async_wrapper
  modules/event_machine_helpers
  modules/safe_deferrable
  modules/state_machine
  modules/statesman_monkey_patch
  util/safe_deferrable
)

%w(modules util).each do |namespace|
  Dir.glob(File.expand_path("ably/#{namespace}/*.rb", File.dirname(__FILE__))).sort.each do |file|
    next if realtime_support_files.include?("#{namespace}/#{File.basename(file, '.rb')}")
    require file
  end
end

require 'ably/auth'
require 'ably/pubsub'
require 'ably/exceptions'
require 'ably/logger'
# Ably::PubSub::Realtime is autoloaded on first reference, see ably/pubsub.rb
require 'ably/pubsub/http'

# Requires the client classes above: it constructs them.
require 'ably/internal'
