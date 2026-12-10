require 'eventmachine'
require 'websocket/driver'
require 'em-http-request'

# Support files that depend on EventMachine or Statesman, left out of ably.rb so that an
# application using only the HTTP client does not load them.
require 'ably/modules/async_wrapper'
require 'ably/modules/event_machine_helpers'
require 'ably/modules/safe_deferrable'
require 'ably/modules/state_machine'
require 'ably/modules/statesman_monkey_patch'
require 'ably/util/safe_deferrable'

require 'ably/modules/event_emitter'

require 'ably/pubsub/realtime/auth'
require 'ably/pubsub/realtime/channel'
require 'ably/pubsub/realtime/channels'
require 'ably/pubsub/realtime/client'
require 'ably/pubsub/realtime/connection'
require 'ably/pubsub/realtime/push'
require 'ably/pubsub/realtime/presence'

require 'ably/models/message_encoders/base'

Dir.glob(File.expand_path("../models/*.rb", File.dirname(__FILE__))).each do |file|
  require file
end

Dir.glob(File.expand_path("realtime/models/*.rb", File.dirname(__FILE__))).each do |file|
  require file
end

require 'ably/models/message_encoders/base'

# The models are shared with the HTTP client and are already loaded by the time the realtime
# client is. The realtime client relies on them being deferrable (and on PaginatedResult
# supporting async_blocking_operations), which needs EventMachine, so those modules are
# mixed in here rather than in the model definitions.
Ably::Models::Message.include Ably::Modules::SafeDeferrable
Ably::Models::PresenceMessage.include Ably::Modules::SafeDeferrable
Ably::Models::ProtocolMessage.include Ably::Modules::SafeDeferrable
Ably::Models::PaginatedResult.include Ably::Modules::AsyncWrapper

require 'ably/pubsub/realtime/client/incoming_message_dispatcher'
require 'ably/pubsub/realtime/client/outgoing_message_dispatcher'

module Ably
  module PubSub
    # Realtime is the namespace of the stateful realtime client and the models it returns.
    #
    # @example
    #   client = Ably::PubSub::Server.create_realtime_client("xxxxx")
    #   channel = client.channel("test")
    #   channel.subscribe do |message|
    #     message[:name] #=> "greeting"
    #   end
    #   channel.publish "greeting", "data"
    #
    module Realtime
      # Refuses construction. This was a convenience alias for the {Ably::PubSub::Realtime::Client}
      # constructor, which no longer accepts direct construction: the package a client is
      # created from is what declares the client's side to the platform, and a client
      # constructed here declares none.
      #
      # Use {Ably::PubSub::Server.create_realtime_client} from the +ably-pubsub-server+ gem.
      #
      # @raise [Ably::Exceptions::DirectConstructionNotSupported] always
      def self.new(*args, **kwargs, &block)
        raise Ably::Internal.direct_construction_error(
          'Ably::PubSub::Realtime.new', 'Ably::PubSub::Server.create_realtime_client(options)'
        )
      end
    end
  end
end
