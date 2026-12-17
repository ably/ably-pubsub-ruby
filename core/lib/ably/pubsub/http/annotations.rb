require 'securerandom'

module Ably
  module PubSub
    module Http
      # Publishes, deletes and retrieves the annotations of a channel's messages.
      #
      # @spec RSAN1, RSAN2, RSAN3
      #
      class Annotations
        include Ably::Modules::Conversions

        # Length in bytes of the random part of a library-generated annotation id (RSAN1c4)
        IDEMPOTENT_LIBRARY_GENERATED_ID_LENGTH = 9

        # @return [Ably::PubSub::Http::Channel]
        # @api private
        attr_reader :channel

        # @param channel [Ably::PubSub::Http::Channel]
        # @api private
        def initialize(channel)
          @channel = channel
        end

        # Publishes an annotation of a message.
        #
        # @spec RSAN1
        #
        # @param message_or_serial [String, Ably::Models::Message] the message to annotate, or its serial
        # @param annotation [Ably::Models::Annotation, Hash] the annotation, which must have a +type+;
        #   +name+, +client_id+, +count+, +data+ and +extras+ are optional
        #
        # @return [void]
        #
        # @example
        #   channel.annotations.publish(message.serial, type: 'reaction:distinct.v1', name: 'like')
        #
        def publish(message_or_serial, annotation)
          send_annotation(message_or_serial, annotation, Ably::Models::Annotation::ACTION.AnnotationCreate)
        end

        # Deletes an annotation of a message: publishes it with the action ANNOTATION_DELETE.
        #
        # @spec RSAN2
        #
        # @param (see #publish)
        #
        # @return [void]
        #
        def delete(message_or_serial, annotation)
          send_annotation(message_or_serial, annotation, Ably::Models::Annotation::ACTION.AnnotationDelete)
        end

        # Retrieves the annotations of a message.
        #
        # @spec RSAN3
        #
        # @param message_or_serial [String, Ably::Models::Message] the message, or its serial
        # @param params [Hash] query parameters, such as +limit+
        #
        # @return [Ably::Models::PaginatedResult<Ably::Models::Annotation>]
        #
        def get(message_or_serial, params = {})
          url = annotations_path(Ably::Models::Annotation.message_serial_from(message_or_serial))
          response = client.get(url, params || {})

          Ably::Models::PaginatedResult.new(response, url, client, coerce_into: 'Ably::Models::Annotation') do |annotation|
            annotation.tap { |item| decode_annotation(item) }
          end
        end

        private

        def client
          channel.client
        end

        def send_annotation(message_or_serial, annotation, action)
          annotation = Ably::Models::Annotation.for_publish(message_or_serial, annotation, action, auth: client.auth)

          annotation.encode(client.encoders, channel.options) # RSAN1c3
          wire = annotation.as_json
          if client.idempotent_rest_publishing && !wire['id'] # RSAN1c4
            wire['id'] = "#{SecureRandom.urlsafe_base64(IDEMPOTENT_LIBRARY_GENERATED_ID_LENGTH)}:0"
          end

          client.post(annotations_path(annotation.message_serial), [wire]) # RSAN1c, RSAN1c6
          nil
        end

        def annotations_path(message_serial)
          "/channels/#{URI.encode_www_form_component(channel.name)}/messages/#{URI.encode_www_form_component(message_serial)}/annotations"
        end

        def decode_annotation(annotation)
          annotation.decode(client.encoders, channel.options)
        rescue Ably::Exceptions::CipherError, Ably::Exceptions::EncoderError => e
          client.logger.error { "Decoding Error on channel '#{channel.name}', annotation type '#{annotation.type}'. #{e.class.name}: #{e.message}" }
        end
      end
    end
  end
end
