require 'ably/models/message_encoders/base'

module Ably::Models
  # Convert an annotation argument to an {Annotation} object and associate it with a protocol
  # message if one is provided
  #
  # @param annotation [Annotation, Hash] An Annotation or a Hash of its attributes
  # @param [Hash] options (see Annotation#initialize)
  #
  # @return [Annotation]
  #
  def self.Annotation(annotation, options = {})
    case annotation
    when Annotation
      annotation.tap do
        annotation.assign_to_protocol_message options[:protocol_message] if options[:protocol_message]
      end
    else
      Annotation.new(annotation, options)
    end
  end

  # An annotation of a message, sent to or received from Ably.
  #
  # @spec TAN1, TAN2
  #
  class Annotation
    include Ably::Modules::Conversions
    include Ably::Modules::Encodeable
    include Ably::Modules::ModelCommon
    extend Ably::Modules::Enum

    # The action of an annotation: +annotation_create+ (0) or +annotation_delete+ (1).
    #
    # @spec TAN2b
    #
    ACTION = ruby_enum('ACTION',
      :annotation_create, # 0
      :annotation_delete  # 1
    )

    # Statically register a default set of encoders for this class (TAN3)
    Ably::Models::MessageEncoders.register_default_encoders self

    # @param attributes [Hash] the annotation's attributes, in wire (camelCase) or Ruby (snake_case) form
    # @param [Hash] options
    # @option options [ProtocolMessage] :protocol_message The ANNOTATION ProtocolMessage the annotation was received in
    # @option options [Logger]          :logger           An optional Logger
    #
    def initialize(attributes = {}, options = {})
      @logger           = options[:logger]
      @protocol_message = options[:protocol_message]
      @raw_hash_object  = attributes || {}

      set_attributes_object @raw_hash_object

      %w(type name client_id encoding).each do |name|
        value = self.attributes[name.to_sym]
        self.attributes[name.to_sym] = ensure_utf_8(name.to_sym, value, allow_nil: true) if value
      end

      self.attributes.freeze
    end

    # A unique ID for this annotation. For an annotation received over realtime without one,
    # +protocolMsgId:index+, as for a Message (TM2a).
    #
    # @spec TAN2a
    #
    # @return [String, nil]
    #
    def id
      attributes.fetch(:id) do
        if assigned_to_protocol_message? && protocol_message.id && protocol_message_index
          "#{protocol_message.id}:#{protocol_message_index}"
        end
      end
    end

    # The action: create or delete.
    #
    # @spec TAN2b
    #
    # @return [ACTION, nil]
    #
    def action
      ACTION(attributes[:action]) if attributes[:action]
    end

    # The client ID of the publisher of this annotation.
    #
    # @spec TAN2c
    #
    # @return [String, nil]
    #
    def client_id
      attributes[:client_id]
    end

    # The name of this annotation, which the annotation type may use to aggregate it.
    #
    # @spec TAN2d
    #
    # @return [String, nil]
    #
    def name
      attributes[:name]
    end

    # A count, for annotation types that aggregate one.
    #
    # @spec TAN2e
    #
    # @return [Integer, nil]
    #
    def count
      attributes[:count]
    end

    # The annotation's payload, decoded as a Message's +data+ is.
    #
    # @spec TAN2f
    #
    # @return [String, Hash, Array, nil]
    #
    def data
      @data ||= attributes[:data].freeze
    end

    # Any transformations of +data+ that remain once it has been decoded.
    #
    # @spec TAN2g
    #
    # @return [String, nil]
    #
    def encoding
      attributes[:encoding]
    end

    # When Ably received the annotation. For an annotation received over realtime without
    # one, the timestamp of its ProtocolMessage, as for a Message (TM2f).
    #
    # @spec TAN2h
    #
    # @return [Time, nil]
    #
    def timestamp
      if attributes[:timestamp]
        as_time_from_epoch(attributes[:timestamp])
      elsif assigned_to_protocol_message?
        protocol_message.timestamp
      end
    end

    # The serial Ably assigned to this annotation.
    #
    # @spec TAN2i
    #
    # @return [String, nil]
    #
    def serial
      attributes[:serial]
    end

    # The serial of the message this annotation annotates.
    #
    # @spec TAN2j
    #
    # @return [String, nil]
    #
    def message_serial
      attributes[:message_serial]
    end

    # The type of the annotation, which the library handles opaquely.
    #
    # @spec TAN2k
    #
    # @return [String, nil]
    #
    def type
      attributes[:type]
    end

    # Arbitrary metadata.
    #
    # @spec TAN2l
    #
    # @return [Hash, nil]
    #
    def extras
      attributes[:extras]
    end

    # The connection ID of the publisher. For an annotation received over realtime without
    # one, the connection ID of its ProtocolMessage, as for a Message (TM2c).
    #
    # @return [String, nil]
    #
    def connection_id
      attributes.fetch(:connection_id) { protocol_message.connection_id if assigned_to_protocol_message? }
    end

    def attributes
      @attributes
    end

    # The annotation in wire form, with camelCase String keys and a numeric +action+
    def as_json(*args)
      attributes.dup.tap do |annotation|
        annotation['action'] = action.to_i if attributes[:action]
      end.as_json.reject { |_key, value| value.nil? }
    end

    def to_json(*args)
      as_json(*args).tap do |annotation|
        decode_binary_data_before_to_json annotation
      end.to_json
    end

    # The size of the annotation, calculated as a Message's is (TO3l8, RSAN1a4)
    #
    # @return [Integer]
    #
    def size
      %w(name data client_id extras).map do |attr|
        value = attributes[attr.to_sym]
        if value.kind_of?(String)
          value.bytesize
        elsif value.nil?
          0
        else
          value.to_json.bytesize
        end
      end.sum
    end

    # The Annotation to send for +publish+ (RSAN1, RTAN1) or +delete+ (RSAN2, RTAN2): a new
    # Annotation with +action+ and +messageSerial+ set, after the validation both clients
    # share. The given annotation is not changed. The data is not yet encoded: call
    # {#encode} with the client's encoders and the channel options next.
    #
    # @param message_or_serial [String, Message] the message to annotate, or its serial
    # @param annotation [Annotation, Hash] the annotation; +type+ is required
    # @param action [ACTION, Symbol, Integer] +annotation_create+ or +annotation_delete+
    # @param auth [Ably::Auth, nil] when given, a +clientId+ on the annotation must be one this
    #   client may use, as for a published message (RSL1m)
    #
    # @return [Annotation]
    #
    # @raise [Ably::Exceptions::InvalidRequest] code 40003 without a message serial or a type
    # @raise [Ably::Exceptions::IncompatibleClientId] for a wildcard or incompatible clientId
    #
    # @spec RSAN1a, RSAN1a3, RSAN1c1, RSAN1c2, RSAN2a, RTAN1a, RTAN2a
    # @api private
    def self.for_publish(message_or_serial, annotation, action, auth: nil)
      message_serial = message_serial_from(message_or_serial)

      unless annotation.kind_of?(Annotation) || annotation.kind_of?(Hash)
        raise invalid_parameter("the annotation must be an Ably::Models::Annotation or a Hash, not #{annotation.class}")
      end
      annotation = Ably::Models.Annotation(annotation)

      if !annotation.type.kind_of?(String) || annotation.type.empty?
        raise invalid_parameter('an annotation must have a type') # RSAN1a3
      end

      if auth && annotation.client_id
        if annotation.client_id == '*'
          raise Ably::Exceptions::IncompatibleClientId.new('Wildcard client_id is reserved and cannot be used when publishing annotations')
        end
        unless auth.can_assume_client_id?(annotation.client_id)
          raise Ably::Exceptions::IncompatibleClientId.new("Cannot publish with client_id '#{annotation.client_id}' as it is incompatible with the current configured client_id '#{auth.client_id}'")
        end
      end

      Annotation.new(
        annotation.attributes.dup.tap do |attributes|
          attributes[:action] = ACTION(action).to_i
          attributes[:message_serial] = message_serial
        end.attributes
      )
    end

    # The serial of the message identified by +message_or_serial+: a serial, or a Message
    # carrying one.
    #
    # @spec RSAN1a, RSAN1a1, RSAN3a
    #
    # @return [String]
    # @raise [Ably::Exceptions::InvalidRequest] code 40003 if there is no serial
    #
    # @api private
    def self.message_serial_from(message_or_serial)
      serial = message_or_serial.kind_of?(Ably::Models::Message) ? message_or_serial.serial : message_or_serial
      unless serial.kind_of?(String) && !serial.empty?
        raise invalid_parameter('the message to annotate must be a message serial, or a Message with a serial')
      end
      serial
    end

    def self.invalid_parameter(reason)
      Ably::Exceptions::InvalidRequest.new(reason, 400, Ably::Exceptions::Codes::INVALID_PARAMETER_VALUE)
    end
    private_class_method :invalid_parameter

    # Assign this annotation to a ProtocolMessage before delivery to Ably
    # @api private
    def assign_to_protocol_message(protocol_message)
      @protocol_message = protocol_message
    end

    # True if this annotation is assigned to a ProtocolMessage, sent or received
    # @api private
    def assigned_to_protocol_message?
      !!@protocol_message
    end

    # The ProtocolMessage this annotation is assigned to
    # @api private
    def protocol_message
      raise RuntimeError, 'Annotation is not yet published with a ProtocolMessage. ProtocolMessage is nil' if @protocol_message.nil?
      @protocol_message
    end

    private

    def raw_hash_object
      @raw_hash_object
    end

    def protocol_message_index
      protocol_message.annotations.map(&:object_id).index(object_id)
    end

    def set_attributes_object(new_attributes)
      @data = nil
      @attributes = IdiomaticRubyWrapper(new_attributes.clone, stop_at: [:data, :extras])
    end

    def logger
      return @logger if @logger
      protocol_message.logger if assigned_to_protocol_message?
    end
  end
end
