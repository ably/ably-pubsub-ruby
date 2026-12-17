# frozen_string_literal: true

require 'json'
require 'msgpack'

module UTS
  # Protocol messages as they cross the wire, independent of the library's own models.
  #
  # The mock WebSocket decodes what the client sends into {Wire::Message}s and encodes
  # what a test sends with {Wire.encode}. Neither goes through Ably::Models::ProtocolMessage,
  # so a test asserts on what was actually sent, and a test can send an action or field
  # the library doesn't know (forwards compatibility, RTN9).
  module Wire
    # TR2, in order from zero.
    ACTIONS = %i[
      heartbeat ack nack connect connected disconnect disconnected close closed error
      attach attached detach detached presence message sync auth activate object
      object_sync annotation ping pong
    ].freeze

    # Keys whose values are application payloads, not protocol fields: their own keys are
    # left as the test wrote them.
    OPAQUE_KEYS = %w[data extras params headers].freeze

    module_function

    # The wire form of a protocol message, as a Hash with String keys.
    #
    # +action+ may be a symbol from {ACTIONS} or an Integer. Symbol keys are written in
    # snake_case and camelised (+connection_details+ becomes +connectionDetails+); String
    # keys are sent as they stand. Nothing inside +data+, +extras+, +params+ or +headers+
    # is renamed.
    def protocol_message(fields)
      wire = camelize(fields)
      action = wire['action']
      wire['action'] = action_number(action) unless action.nil?
      wire
    end

    def action_number(action)
      return action if action.kind_of?(Integer)

      ACTIONS.index(action.to_s.downcase.to_sym) or raise ArgumentError, "unknown protocol action #{action.inspect}"
    end

    def action_name(number)
      ACTIONS[number] || number
    end

    # Encodes a wire Hash for a connection using +protocol+ (+:json+ or +:msgpack+).
    # Returns +[data, binary]+.
    def encode(wire, protocol)
      protocol == :msgpack ? [MessagePack.pack(wire), true] : [JSON.generate(wire), false]
    end

    def decode(data, binary)
      Message.new(binary ? MessagePack.unpack(data) : JSON.parse(data))
    end

    def camelize(value, opaque: false)
      case value
      when Hash
        value.each_with_object({}) do |(key, item), out|
          name = key.kind_of?(Symbol) && !opaque ? camel(key.to_s) : key.to_s
          out[name] = camelize(item, opaque: opaque || OPAQUE_KEYS.include?(name))
        end
      when Array
        value.map { |item| camelize(item, opaque: opaque) }
      else
        value
      end
    end

    def camel(name)
      head, *rest = name.split('_')
      head + rest.map(&:capitalize).join
    end

    def snake(name)
      name.gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase
    end

    # A decoded wire value with snake_case readers: +msg.connection_details.connection_key+
    # reads +connectionDetails.connectionKey+. A field that isn't present reads as nil.
    # +[]+ takes the wire name, and +to_h+ gives the raw Hash.
    class Node
      def initialize(hash)
        @hash = hash
      end

      def [](key)
        wrap(@hash[key.to_s])
      end

      def key?(key)
        @hash.key?(key.to_s)
      end

      def to_h
        @hash
      end

      def ==(other)
        other.kind_of?(Node) ? to_h == other.to_h : to_h == other
      end

      def respond_to_missing?(_name, _include_private = false)
        true
      end

      def method_missing(name, *args)
        return super unless args.empty? && !name.to_s.end_with?('=', '!', '?')

        self[Wire.camel(name.to_s)]
      end

      def inspect
        "#<#{self.class.name} #{@hash.inspect}>"
      end

      private

      def wrap(value)
        case value
        when Hash then Node.new(value)
        when Array then value.map { |item| wrap(item) }
        else value
        end
      end
    end

    # A protocol message the client sent. +action+ is a symbol from {ACTIONS}, so
    # +msg.action == :attach+ reads as the specification's +msg.action == ATTACH+.
    class Message < Node
      def action
        Wire.action_name(to_h['action'])
      end
    end
  end
end
