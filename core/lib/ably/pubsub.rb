module Ably
  # The namespace of Ably's Pub/Sub packages. The implementation lives here
  # (+Ably::PubSub::Http+, +Ably::PubSub::Realtime+ and their models), and each per-side
  # package adds its own factory module alongside — +Ably::PubSub::Server+ from the
  # +ably-pubsub-server+ gem.
  #
  # This file only opens the namespace. Files that declare into it with the compact form
  # (+module Ably::PubSub::Http+) need it to exist already, so it is required first.
  module PubSub
    # The realtime client is loaded on first reference rather than with the rest of the
    # library. It brings in EventMachine, the websocket transport and em-http-request, which
    # an application using only the HTTP client never needs to load (see issue #468).
    autoload :Realtime, 'ably/pubsub/realtime'

    # Whether the realtime client has been loaded. Unlike +defined?(Ably::PubSub::Realtime::Client)+,
    # this does not trigger the autoload.
    #
    # @return [Boolean]
    # @api private
    def self.realtime_loaded?
      autoload?(:Realtime).nil?
    end
  end
end
