require 'base64'

module Ably
  module PubSub
    module Realtime
      # The client's realtime channels (RTS).
      class Channels
        include Enumerable

        # @api private
        def initialize(client)
          @client = client
          @mutex = Mutex.new
          @channels = {}
        end

        # Returns the channel called +name+, creating it if needed (RTS3a). Options given for
        # an existing channel replace its options, unless they would need a reattach
        # (RTS3c1): use {Channel#set_options} for those.
        # @return [Ably::PubSub::Realtime::Channel]
        def get(name, channel_options = nil, **keyword_options)
          channel_options = merge_options(channel_options, keyword_options)
          @mutex.synchronize do
            channel = @channels[name]
            if channel
              channel.update_options_from_get(channel_options) if channel_options # RTS3c
              channel
            else
              @channels[name] = Ably::PubSub::Realtime::Channel.new(@client, name, channel_options || {})
            end
          end
        end
        alias [] get

        # A derived channel (RTS5): +[filter=<base64 JMESPath>]name+, with channel params
        # appended (RTS5a2).
        # @return [Ably::PubSub::Realtime::Channel]
        def get_derived(name, derive_options, channel_options = nil, **keyword_options)
          channel_options = merge_options(channel_options, keyword_options)
          filter = derive_options.respond_to?(:filter) ? derive_options.filter : derive_options.to_h[:filter]
          qualifier = "filter=#{Base64.urlsafe_encode64(filter.to_s)}"
          params = channel_options && Ably::Models::ChannelOptions(channel_options).params
          unless params.nil? || params.empty?
            qualifier += "?#{params.map { |key, value| "#{key}=#{value}" }.join('&')}"
          end
          get("[#{qualifier}]#{name}", channel_options)
        end

        # True if a channel called +name+ exists (RTS2).
        def exists?(name)
          @mutex.synchronize { @channels.key?(name) }
        end

        # The names of the channels (RTS2).
        # @return [Array<String>]
        def names
          @mutex.synchronize { @channels.keys }
        end

        def each(&block)
          all.each(&block)
        end

        def length
          @mutex.synchronize { @channels.length }
        end
        alias count length
        alias size length

        # Removes the channel called +name+ (RTS4). The channel must be INITIALIZED, DETACHED
        # or FAILED (RTS4d); otherwise raises 90011 (RTS4e). A name with no channel is
        # ignored (RTS4c).
        def release(name)
          @mutex.synchronize do
            channel = @channels[name]
            return nil unless channel

            unless %i[initialized detached failed].include?(channel.raw_state)
              raise Ably::Exceptions::InvalidState.new(
                "Channel '#{name}' is #{channel.raw_state}: detach it before releasing it", 400, 90011
              )
            end

            @channels.delete(name)
          end
          nil
        end

        # @api private
        def all
          @mutex.synchronize { @channels.values }
        end

        # ---- Called on the IO thread by the connection manager ---------------------------

        # @api private
        def handle_protocol_message(message)
          channel = @mutex.synchronize { @channels[message.channel] }
          if channel
            channel.handle_protocol_message(message)
          else
            @client.logger.debug { "Channels: no channel #{message.channel.inspect} for a ProtocolMessage" }
          end
        end

        # @api private: RTL3d.
        def connection_connected(resumed)
          all.each { |channel| channel.connection_connected(resumed) }
        end

        # @api private: RTL3c.
        def connection_suspended(error)
          all.each { |channel| channel.connection_suspended(error) }
        end

        # @api private: RTL3a.
        def connection_failed(error)
          all.each { |channel| channel.connection_failed(error) }
        end

        # @api private: RTL3b.
        def connection_closed(error)
          all.each { |channel| channel.connection_closed(error) }
        end

        # @api private: RTL13c.
        def connection_not_connected
          all.each(&:cancel_retry)
        end

        # @api private: RTN11d.
        def reinitialize
          all.each(&:reinitialize)
        end

        # @api private: RTN16j.
        def set_channel_serials(serials)
          serials.to_h.each { |name, serial| get(name.to_s).properties.channel_serial = serial }
        end

        # @api private: RTN16g, the serials of every attached channel.
        def channel_serials
          all.each_with_object({}) do |channel, serials|
            serials[channel.name] = channel.properties.channel_serial if channel.raw_state == :attached
          end
        end

        # @api private
        def prepare_after_fork
          all.each(&:prepare_after_fork)
        end

        private

        def merge_options(channel_options, keyword_options)
          return channel_options if keyword_options.empty?

          base = channel_options ? Ably::Models::ChannelOptions(channel_options).to_h : {}
          base.merge(keyword_options)
        end
      end
    end
  end
end
