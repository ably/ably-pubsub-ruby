module Ably
  # A listener registration returned by +on+, +once+ and +subscribe+. Pass it to +off+ or
  # +unsubscribe+, or call {#unsubscribe} on it, to remove the listener.
  class Subscription
    # @api private
    attr_reader :events, :callback

    # @api private
    def initialize(owner, events, callback, once: false, filter: nil)
      @owner = owner
      @events = events
      @callback = callback
      @once = once
      @filter = filter
    end

    # @api private
    def once?
      @once
    end

    # @api private
    def matches?(event, args)
      return false unless @events.empty? || @events.include?(event)

      @filter ? @filter.call(*args) : true
    end

    # Removes the listener.
    def unsubscribe
      @owner.__send__(:remove_subscription, self)
      nil
    end
    alias off unsubscribe

    def to_proc
      @callback
    end
  end

  module PubSub
    module Realtime
      # Listeners that run on the client's dispatch thread. +on+, +once+ and +off+ may be
      # called from any thread; events are emitted from the IO thread.
      #
      # @api private
      module EventEmitter
        # Registers a listener for the named events, or for every event when none is named.
        # @return [Ably::Subscription]
        def on(*events, &block)
          add_subscription(events, block, once: false)
        end

        # Like {#on}, but the listener runs once and is then removed.
        # @return [Ably::Subscription]
        def once(*events, &block)
          add_subscription(events, block, once: true)
        end

        # Removes listeners. With a block or {Ably::Subscription}, removes that listener (for
        # the named events, or for all); with only event names, every listener for them; with
        # nothing, every listener.
        def off(*events, &block)
          target = events.last.kind_of?(Ably::Subscription) ? events.pop : nil
          target ||= block
          names = events.map { |event| coerce_event(event) }
          emitter_mutex.synchronize do
            subscriptions.reject! do |subscription|
              next false if target && !(subscription.equal?(target) || subscription.callback.equal?(target))
              next true if names.empty?

              remaining = subscription.events - names
              if subscription.events.empty? || remaining.empty?
                true
              else
                subscription.events.replace(remaining)
                false
              end
            end
          end
          nil
        end

        private

        def add_subscription(events, block, once:, filter: nil)
          raise ArgumentError, 'a block is required' unless block

          names = events.flatten.map { |event| coerce_event(event) }
          Ably::Subscription.new(self, names, block, once: once, filter: filter).tap do |subscription|
            emitter_mutex.synchronize { subscriptions << subscription }
          end
        end

        def remove_subscription(subscription)
          emitter_mutex.synchronize { subscriptions.delete(subscription) }
        end

        # Hands +args+ to every listener for +event+ on the dispatch thread. Called on the IO
        # thread. +view+ makes this object's state read as of this event inside the listeners.
        def emit_event(event, args, view: nil)
          event = coerce_event(event)
          matched = emitter_mutex.synchronize do
            found = subscriptions.select { |subscription| subscription.matches?(event, args) }
            found.each { |subscription| subscriptions.delete(subscription) if subscription.once? }
            found
          end
          matched.each { |subscription| emitter_dispatcher.dispatch(subscription.callback, args, view) }
        end

        def coerce_event(event)
          event.respond_to?(:to_sym) ? event.to_sym : event
        end

        def subscriptions
          @subscriptions ||= []
        end

        def emitter_mutex
          @emitter_mutex ||= Mutex.new
        end
      end
    end
  end
end
