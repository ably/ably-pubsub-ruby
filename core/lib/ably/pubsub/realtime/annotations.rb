module Ably
  module PubSub
    module Realtime
      # The annotations of a realtime channel's messages (RTL26, RTAN). +publish+ and
      # +delete+ send an ANNOTATION ProtocolMessage and block until it is acknowledged;
      # +get+ uses the REST API.
      class Annotations
        include Ably::Modules::Conversions

        # @api private
        attr_reader :channel

        # @api private
        def initialize(channel)
          @channel = channel
          @listeners = Ably::PubSub::Realtime::Channel::MessageEmitter.new(channel, key: ->(annotation) { annotation.type.to_s })
        end

        # Publishes an annotation of a message (RTAN1), blocking until the server
        # acknowledges it.
        #
        # @param message_or_serial [String, Ably::Models::Message] the message, or its serial
        # @param annotation [Ably::Models::Annotation, Hash] needs a +type+
        # @return [void]
        def publish(message_or_serial, annotation, timeout: nil)
          send_annotation(message_or_serial, annotation, :annotation_create, timeout)
        end

        # Deletes an annotation of a message (RTAN2): publishes it with the action
        # ANNOTATION_DELETE.
        # @return [void]
        def delete(message_or_serial, annotation, timeout: nil)
          send_annotation(message_or_serial, annotation, :annotation_delete, timeout)
        end

        # The annotations of a message, from the REST API (RTAN3).
        # @return [Ably::Models::PaginatedResult<Ably::Models::Annotation>]
        def get(message_or_serial, params = {})
          channel.rest_channel.annotations.get(message_or_serial, params)
        end

        # Registers a listener for annotations, optionally only those of the given types
        # (RTAN4), then attaches the channel unless +attach_on_subscribe+ is false (RTAN4d).
        # @return [Ably::Subscription]
        def subscribe(*types, timeout: nil, &block)
          raise ArgumentError, 'a block is required' unless block

          subscription = @listeners.add(types.flatten.map(&:to_s), block, nil)
          warn_unless_subscribe_mode
          channel.attach_implicitly(timeout) if channel.options.attach_on_subscribe
          subscription
        end

        # Removes annotation listeners (RTAN5): the given block or subscription, for +types+
        # or all types; with nothing, every listener.
        def unsubscribe(*types, &block)
          target = types.last.kind_of?(Ably::Subscription) ? types.pop : nil
          @listeners.remove(types.flatten.map(&:to_s), target || block)
          nil
        end

        # @api private: an ANNOTATION ProtocolMessage, on the IO thread (RTAN4b).
        def handle_annotations(protocol_message)
          protocol_message.annotations.each do |annotation|
            begin
              annotation.decode(client.encoders, channel.options)
            rescue Ably::Exceptions::CipherError, Ably::Exceptions::EncoderError => e
              client.logger.error { "Channel '#{channel.name}': could not decode annotation: #{e.message}" }
            end
            @listeners.emit(annotation)
          end
        end

        private

        def client
          channel.client
        end

        def send_annotation(message_or_serial, annotation, action, timeout)
          annotation = Ably::Models::Annotation.for_publish(message_or_serial, annotation, action, auth: client.auth)
          annotation.encode(client.encoders, channel.options) # RTAN1a
          protocol_message = { action: :annotation, channel: channel.name_for_wire, annotations: [annotation.as_json] }
          channel.send_and_wait(protocol_message, timeout, action == :annotation_create ? 'annotation publish' : 'annotation delete')
          nil
        end

        # RTAN4e, RTAN4e1: once attached, a listener is useless without ANNOTATION_SUBSCRIBE.
        def warn_unless_subscribe_mode
          return unless channel.raw_state == :attached
          return if Array(channel.modes).include?(:annotation_subscribe)

          client.logger.warn do
            "Channel '#{channel.name}': subscribed to annotations, but the channel was attached without the ANNOTATION_SUBSCRIBE mode, so none will arrive"
          end
        end
      end
    end
  end
end
