require 'base64'
require 'json'

module Ably::Models
  # Convert a patches argument to a {MessagePatches} object
  #
  # @param patches [MessagePatches, Hash, nil] A MessagePatches or a Hash of its attributes
  #
  # @return [MessagePatches, nil]
  #
  def self.MessagePatches(patches)
    case patches
    when MessagePatches, nil
      patches
    else
      MessagePatches.new(patches)
    end
  end

  # Shared by the message patch types.
  # @api private
  module MessagePatchModel
    include Ably::Modules::ModelCommon

    def self.included(base)
      base.extend(Ably::Modules::ModelCommon::ClassMethods)
    end

    def attributes
      @hash_object
    end

    private

    # The frozen attributes wrapper of a Hash (or wrapped Hash) of attributes.
    def wrap(attributes, stop_at = [])
      attributes = attributes.attributes if attributes.kind_of?(IdiomaticRubyWrapper)
      IdiomaticRubyWrapper((attributes || {}).clone, stop_at: stop_at).tap(&:freeze)
    end

    def coerce(klass, value)
      value.kind_of?(klass) ? value : klass.new(value)
    end

    def coerce_each(klass, values)
      (values.kind_of?(Array) ? values : [values]).map { |value| coerce(klass, value) }.freeze
    end

    # The 40013 error of an operation that can't be sent or applied.
    def invalid_patch(message)
      Ably::Exceptions::InvalidRequest.new(message, 400, Ably::Exceptions::Codes::INVALID_MESSAGE_DATA_OR_ENCODING)
    end
  end

  # The changes that a message whose action is MESSAGE_PATCH makes to the message with the
  # same serial: to values inside its JSON +data+, and to fields of its +extras+.
  #
  # Construct it from a Hash, whose +data+ and +extras+ may hold the operation types or
  # Hashes of their attributes:
  #
  # @example
  #   Ably::Models::MessagePatches.new(
  #     data: [Ably::Models::MessagePatchDataOperation.new(op: 'append', path: '/text', data: 'lo')],
  #     extras: { headers: [{ op: 'set', key: 'status', value: 'complete' }] }
  #   )
  #
  # @spec MPA1, MPA2
  #
  class MessagePatches
    include MessagePatchModel

    # @param attributes [Hash] +data+ (an Array of operations) and +extras+
    #
    def initialize(attributes = {})
      @hash_object = wrap(attributes, [:data, :extras])
    end

    # The operations that change the message's +data+, applied in order.
    #
    # @spec MPA2a
    #
    # @return [Array<MessagePatchDataOperation>, nil]
    #
    def data
      return @data if defined?(@data)
      @data = attributes[:data].nil? ? nil : coerce_each(MessagePatchDataOperation, attributes[:data])
    end

    # The operations that change fields of the message's +extras+.
    #
    # @spec MPA2b
    #
    # @return [MessagePatches::Extras, nil]
    #
    def extras
      return @extras if defined?(@extras)
      @extras = attributes[:extras].nil? ? nil : coerce(Extras, attributes[:extras])
    end

    # The patches as given, with wire (camelCase) names. Operation data is not encoded:
    # see {#encode_for_wire}.
    #
    # @return [Hash]
    #
    def as_json(*args)
      {
        'data' => data && data.map(&:as_json),
        'extras' => extras && extras.as_json
      }.reject { |_key, value| value.nil? }
    end

    # The patches as they are sent to Ably, with the +data+ of each data operation encoded
    # per MPD3. Raises without changing anything if an operation can't be sent.
    #
    # @spec MPD3, RSL15g, RTL32f
    #
    # @param binary_protocol [Boolean] true when the request or ProtocolMessage is sent as MessagePack
    #
    # @return [Hash] the wire form, with String keys
    #
    # @raise [Ably::Exceptions::InvalidRequest] code 40013, status 400, for an operation MPD3b rejects
    #
    # @api private
    def encode_for_wire(binary_protocol:)
      wire = {}
      unless data.nil?
        wire['data'] = data.each_with_index.map do |operation, index|
          operation.encode_for_wire(binary_protocol: binary_protocol, index: index)
        end
      end
      wire['extras'] = extras.as_json unless extras.nil?
      wire
    end

    # These patches as decoded on receipt: the +data+ and +encoding+ of each data operation
    # are left as received, except that Base64 is decoded to binary (MPD4d).
    #
    # @spec MPD4
    #
    # @return [MessagePatches]
    #
    # @api private
    def decode_from_wire
      return self if data.nil?
      MessagePatches.new('data' => data.map(&:decode_from_wire), 'extras' => attributes[:extras])
    end

    # The operations of a {MessagePatches} that change fields of the message's +extras+.
    #
    # @spec MPA2b
    #
    class Extras
      include MessagePatchModel

      # @param attributes [Hash] +headers+, +userClaim+ (or +user_claim+) and +privileged+
      #
      def initialize(attributes = {})
        @hash_object = wrap(attributes, [:headers, :user_claim, :privileged])
      end

      # The operations that change the message's +extras.headers+, applied in order.
      #
      # @spec MPA2b1
      #
      # @return [Array<MessagePatchHeaderOperation>, nil]
      #
      def headers
        return @headers if defined?(@headers)
        @headers = attributes[:headers].nil? ? nil : coerce_each(MessagePatchHeaderOperation, attributes[:headers])
      end

      # The operation that sets or removes the message's +extras.userClaim+. Only Ably sets it.
      #
      # @spec MPA2b2
      #
      # @return [MessagePatchUserClaimOperation, nil]
      #
      def user_claim
        return @user_claim if defined?(@user_claim)
        @user_claim = attributes[:user_claim].nil? ? nil : coerce(MessagePatchUserClaimOperation, attributes[:user_claim])
      end

      # The operation that removes the message's +extras.privileged+. Only Ably sets it.
      #
      # @spec MPA2b3
      #
      # @return [MessagePatchPrivilegedOperation, nil]
      #
      def privileged
        return @privileged if defined?(@privileged)
        @privileged = attributes[:privileged].nil? ? nil : coerce(MessagePatchPrivilegedOperation, attributes[:privileged])
      end

      # @return [Hash] the wire form, with String keys
      def as_json(*args)
        {
          'headers' => headers && headers.map(&:as_json),
          'userClaim' => user_claim && user_claim.as_json,
          'privileged' => privileged && privileged.as_json
        }.reject { |_key, value| value.nil? }
      end
    end
  end

  # An operation that changes a message's +data+, or a value inside it.
  #
  # @spec MPD1, MPD2
  #
  class MessagePatchDataOperation
    include MessagePatchModel

    # @param attributes [Hash] +op+, +path+, +data+ and +encoding+. A +data+ key whose value
    #   is nil sets JSON null; leave the key out for an operation without data
    #
    def initialize(attributes = {})
      @hash_object = wrap(attributes, [:data])
    end

    # The operation: +set+, +append+ or +remove+.
    #
    # @spec MPD2a
    #
    # @return [String]
    #
    def op
      attributes[:op]
    end

    # A JSON Pointer (RFC 6901) to a value inside the message's data, or nil for the whole of it.
    #
    # @spec MPD2b
    #
    # @return [String, nil]
    #
    def path
      attributes[:path]
    end

    # The value the operation uses: a String, binary (an ASCII-8BIT String), or any
    # JSON-encodable value. Received with the encoding +json+, it is JSON text.
    #
    # @spec MPD2c
    #
    # @return [Object, nil]
    #
    def data
      attributes[:data]
    end

    # Absent, or +json+ when +data+ holds JSON text.
    #
    # @spec MPD2d
    #
    # @return [String, nil]
    #
    def encoding
      attributes[:encoding]
    end

    # True if the operation has data, including nil data, which sets JSON null.
    #
    # @return [Boolean]
    #
    # @api private
    def has_data?
      attributes.has_key?(:data)
    end

    # @return [Hash] the wire form as given, with String keys; +data+ is not encoded
    def as_json(*args)
      wire = { 'op' => op }
      wire['path'] = path unless path.nil?
      wire['data'] = data if has_data?
      wire['encoding'] = encoding unless encoding.nil?
      wire
    end

    # This operation as it is sent to Ably (MPD3).
    #
    # @param binary_protocol [Boolean] true when sent as MessagePack
    # @param index [Integer, nil] the operation's index in +patches.data+, for the error message
    #
    # @raise [Ably::Exceptions::InvalidRequest] code 40013 if MPD3b rejects the operation
    #
    # @api private
    def encode_for_wire(binary_protocol:, index: nil)
      wire = { 'op' => op }
      wire['path'] = path unless path.nil?
      return wire unless has_data? # MPD3d

      unless encoding.nil? || encoding == 'json' # MPD3b
        raise invalid_patch("#{describe(index)} has the encoding #{encoding.inspect}; only json is supported")
      end

      if binary?(data)
        if !(path.nil? || path.empty?) || encoding == 'json' # MPD3b
          raise invalid_patch("#{describe(index)} has binary data, which is only allowed without a path or an encoding")
        end

        if binary_protocol # MPD3e
          wire['data'] = data
        else
          wire['data'] = ::Base64.strict_encode64(data)
          wire['encoding'] = 'base64'
        end
      elsif data.kind_of?(String) # MPD3a
        wire['data'] = data
        wire['encoding'] = encoding unless encoding.nil?
      else # MPD3c
        wire['data'] = ::JSON.generate(data)
        wire['encoding'] = 'json'
      end
      wire
    end

    # This operation as decoded on receipt (MPD4): Base64 data is decoded to binary, and
    # +base64+ removed from the end of the encoding. Anything else is left as received.
    #
    # @return [MessagePatchDataOperation]
    #
    # @api private
    def decode_from_wire
      return self unless data.kind_of?(String) && encoding.kind_of?(String)

      parts = encoding.split('/')
      return self unless parts.last && parts.last.casecmp('base64').zero?

      remaining = parts[0...-1].join('/')
      decoded = { 'op' => op, 'data' => ::Base64.decode64(data) }
      decoded['path'] = path unless path.nil?
      decoded['encoding'] = remaining unless remaining.empty?
      MessagePatchDataOperation.new(decoded)
    end

    private

    def binary?(value)
      value.kind_of?(String) && value.encoding == ::Encoding::ASCII_8BIT
    end

    def describe(index)
      "patch data operation#{index.nil? ? '' : " #{index}"} (#{op} at #{path.to_s.inspect})"
    end
  end

  # An operation that changes a header in a message's +extras.headers+.
  #
  # @spec MPH1, MPH2
  #
  class MessagePatchHeaderOperation
    include MessagePatchModel

    # @param attributes [Hash] +op+, +key+ and +value+
    #
    def initialize(attributes = {})
      @hash_object = wrap(attributes, [:value])
    end

    # The operation: +set+ or +remove+.
    #
    # @spec MPH2a
    #
    # @return [String]
    #
    def op
      attributes[:op]
    end

    # The name of the header.
    #
    # @spec MPH2b
    #
    # @return [String]
    #
    def key
      attributes[:key]
    end

    # The new value of the header, for +set+: a String, number or boolean.
    #
    # @spec MPH2c
    #
    # @return [String, Numeric, Boolean, nil]
    #
    def value
      attributes[:value]
    end

    # @return [Hash] the wire form, with String keys
    def as_json(*args)
      wire = { 'op' => op, 'key' => key }
      wire['value'] = value if attributes.has_key?(:value)
      wire
    end
  end

  # An operation that sets or removes a message's +extras.userClaim+.
  #
  # @spec MPU1, MPU2
  #
  class MessagePatchUserClaimOperation
    include MessagePatchModel

    # @param attributes [Hash] +op+ and +value+
    #
    def initialize(attributes = {})
      @hash_object = wrap(attributes)
    end

    # The operation: +set+ or +remove+.
    #
    # @spec MPU2a
    #
    # @return [String]
    #
    def op
      attributes[:op]
    end

    # The claim, for +set+.
    #
    # @spec MPU2b
    #
    # @return [String, nil]
    #
    def value
      attributes[:value]
    end

    # @return [Hash] the wire form, with String keys
    def as_json(*args)
      wire = { 'op' => op }
      wire['value'] = value unless value.nil?
      wire
    end
  end

  # An operation that removes a message's +extras.privileged+.
  #
  # @spec MPP1, MPP2
  #
  class MessagePatchPrivilegedOperation
    include MessagePatchModel

    # @param attributes [Hash] +op+
    #
    def initialize(attributes = {})
      @hash_object = wrap(attributes)
    end

    # The operation, which is +remove+.
    #
    # @spec MPP2a
    #
    # @return [String]
    #
    def op
      attributes[:op]
    end

    # @return [Hash] the wire form, with String keys
    def as_json(*args)
      { 'op' => op }
    end
  end
end
