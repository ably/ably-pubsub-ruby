require 'ably/pubsub/realtime/runtime'
require 'ably/pubsub/realtime/event_emitter'
require 'ably/pubsub/realtime/backoff'
require 'ably/pubsub/realtime/recovery_key_context'
require 'ably/pubsub/realtime/websocket_transport'
require 'ably/pubsub/realtime/auth'
require 'ably/pubsub/realtime/connection'
require 'ably/pubsub/realtime/connection_manager'
require 'ably/pubsub/realtime/presence'
require 'ably/pubsub/realtime/annotations'
require 'ably/pubsub/realtime/channel'
require 'ably/pubsub/realtime/channels'
require 'ably/pubsub/realtime/client'

module Ably
  module PubSub
    # Realtime is the namespace of the stateful realtime client and the models it returns.
    #
    # @example
    #   client = Ably::PubSub::Server.create_realtime_client(key: 'app.key:secret')
    #   channel = client.channels.get('test')
    #   channel.subscribe { |message| puts message.name }
    #   channel.publish('greeting', 'data')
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

      # Process-level hooks for realtime clients: closing them when the process exits
      # (+close_on_exit+) and restarting their threads in a forked child
      # (+reconnect_after_fork+).
      #
      # @api private
      module Lifecycle
        EXIT_CLOSE_TIMEOUT = 2

        @clients = ObjectSpace::WeakMap.new
        @mutex = Mutex.new
        @installed = false

        class << self
          def register(client)
            @mutex.synchronize do
              @clients[client] = true
              install unless @installed
            end
          end

          def clients
            @mutex.synchronize { @clients.keys }
          end

          # Closes every live client created with +close_on_exit+, so the server sees a
          # clean CLOSE rather than a dropped connection. Waits at most
          # {EXIT_CLOSE_TIMEOUT} seconds of real time in all, whatever the client's clock.
          def close_all
            closers = clients.map do |client|
              next unless client.options[:close_on_exit]
              next if %i[closed failed initialized].include?(client.connection.state)

              Thread.new do
                client.close
              rescue StandardError
                nil
              end
            end.compact
            deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + EXIT_CLOSE_TIMEOUT
            closers.each do |closer|
              closer.join([deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max)
            end
          end

          # In a forked child the parent's threads are gone: restart each client's.
          def after_fork_in_child
            clients.each do |client|
              next unless client.options[:reconnect_after_fork]

              client.reset_after_fork
            end
          end

          private

          def install
            @installed = true
            at_exit { close_all }
            Process.singleton_class.prepend(ForkHook) if Process.respond_to?(:_fork)
          end
        end

        # Ruby 3.1+ calls Process._fork for every fork.
        module ForkHook
          def _fork
            pid = super
            Lifecycle.after_fork_in_child if pid.zero?
            pid
          end
        end
      end
    end
  end
end
