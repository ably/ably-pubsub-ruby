require 'ably/models/message_encoders/base'

module Ably::Models
  # Convert messsage argument to a {Message} object and associate with a protocol message if provided
  #
  # @param message [Message,Hash] A message object or Hash of message properties
  # @param [Hash] options (see Message#initialize)
  #
  # @return [Message]
  #
  def self.Message(message, options = {})
    case message
    when Message
      message.tap do
        message.assign_to_protocol_message options[:protocol_message] if options[:protocol_message]
      end
    else
      Message.new(message, options)
    end
  end

  # Contains an individual message that is sent to, or received from, Ably.
  #
  class Message
    include Ably::Modules::Conversions
    include Ably::Modules::Encodeable
    include Ably::Modules::ModelCommon
    extend Ably::Modules::Enum

    # Describes the possible actions for a message.
    #
    # @spec TM5
    #
    ACTION = ruby_enum('ACTION',
      :message_create,    # 0
      :message_update,    # 1
      :message_delete,    # 2
      :meta,              # 3
      :message_summary,   # 4
      :message_append,    # 5
      :message_patch,     # 6
    )

    # Statically register a default set of encoders for this class
    Ably::Models::MessageEncoders.register_default_encoders self

    # {Message} initializer
    #
    # @spec TM2, TM3
    #
    # @param  attributes [Hash]             object with the underlying message detail key value attributes
    # @param  [Hash]      options           an options Hash for this initializer
    # @option options     [ProtocolMessage] :protocol_message  An optional protocol message to assocate the presence message with
    # @option options     [Logger]          :logger            An optional Logger to be used by {Ably::Modules::SafeDeferrable} if an exception is caught in a callback
    #
    def initialize(attributes, options = {})
      @logger           = options[:logger] # Logger expected for SafeDeferrable
      @protocol_message = options[:protocol_message]
      @raw_hash_object  = attributes

      set_attributes_object attributes

      self.attributes[:name] = ensure_utf_8(:name, name, allow_nil: true) if name
      self.attributes[:client_id] = ensure_utf_8(:client_id, client_id, allow_nil: true) if client_id
      self.attributes[:encoding] = ensure_utf_8(:encoding,  encoding,  allow_nil: true) if encoding

      self.attributes.freeze
    end

    # The client ID of the publisher of this message.
    #
    # @spec RSL1g1, TM2b
    #
    # @return [String]
    #
    def client_id
      attributes[:client_id]
    end

    # This is typically empty, as all messages received from Ably are automatically decoded client-side using this value.
    # However, if the message encoding cannot be processed, this attribute contains the remaining transformations
    # not applied to the data payload.
    #
    # @spec TM2e
    #
    # @return [String]
    #
    def encoding
      attributes[:encoding]
    end

    # The event name.
    #
    # @spec TM2g
    #
    # @return [String]
    #
    def name
      attributes[:name]
    end

    # The message payload, if provided.
    #
    # @spec TM2d
    #
    # @return [Hash, nil]
    #
    def data
      @data ||= attributes[:data].freeze
    end

    # A Unique ID assigned by Ably to this message.
    #
    # @spec TM2a
    #
    # @return [String]
    #
    def id
      attributes.fetch(:id) do
        # TM2a: from the ProtocolMessage's id, if it has one.
        "#{protocol_message.id}:#{protocol_message_index}" if assigned_to_protocol_message? && protocol_message.id
      end
    end

    # The connection ID of the publisher of this message.
    #
    # @spec TM2c
    #
    # @return [String]
    #
    def connection_id
      attributes.fetch(:connection_id) { protocol_message.connection_id if assigned_to_protocol_message? }
    end

    # Timestamp of when the message was received by Ably, as milliseconds since the Unix epoch.
    #
    # @spec TM2f
    #
    # @return [Integer]
    #
    def timestamp
      if attributes[:timestamp]
        as_time_from_epoch(attributes[:timestamp])
      else
        protocol_message.timestamp
      end
    end

    # The action type of this message.
    #
    # @spec TM2j
    #
    # @return [ACTION, nil]
    #
    def action
      ACTION(attributes[:action]) if attributes[:action]
    end

    # An opaque string that uniquely identifies the message within a channel.
    #
    # @spec TM2r
    #
    # @return [String, nil]
    #
    def serial
      attributes[:serial]
    end

    # Version information about this message, as received. A version received without a
    # +serial+ or +timestamp+, or a message received without a version, takes them from the
    # message's own +serial+ and +timestamp+ (TM2s1, TM2s2). Nil for a message with no
    # version, serial or timestamp, such as one constructed to be published.
    #
    # @spec TM2s
    #
    # @return [MessageVersion, nil]
    #
    def version
      return @version if @version
      return @version = attributes[:version] if attributes[:version].kind_of?(MessageVersion)
      return nil unless attributes[:version] || serial || timestamp_ms

      version_attributes = IdiomaticRubyWrapper((attributes[:version] || {}).dup, stop_at: [:metadata])
      version_attributes[:serial] = serial if version_attributes[:serial].nil? && serial
      version_attributes[:timestamp] = timestamp_ms if version_attributes[:timestamp].nil? && timestamp_ms
      @version = MessageVersion.new(version_attributes.attributes)
    end

    # A summary of the annotations of this message, empty when it has none.
    #
    # @spec TM2u
    #
    # @return [MessageAnnotations]
    #
    def annotations
      @annotations ||= case attributes[:annotations]
      when MessageAnnotations
        attributes[:annotations]
      else
        MessageAnnotations.new(attributes[:annotations])
      end
    end

    # The changes a message whose action is MESSAGE_PATCH makes to the message with the same
    # serial. Populate it, as a {MessagePatches} or a Hash of its attributes, on the message
    # passed to +patch_message+.
    #
    # @spec TM2v
    #
    # @return [MessagePatches, nil]
    #
    def patches
      @patches ||= Ably::Models.MessagePatches(attributes[:patches])
    end

    # Timestamp of when the message was created.
    #
    # @return [Time, nil]
    #
    def created_at
      as_time_from_epoch(attributes[:created_at]) if attributes[:created_at]
    end

    # Timestamp of when the message was last updated.
    #
    # @return [Time, nil]
    #
    def updated_at
      as_time_from_epoch(attributes[:updated_at]) if attributes[:updated_at]
    end

    def attributes
      @attributes
    end

    # Return a JSON ready object from the underlying #attributes using Ably naming conventions for keys
    def as_json(*args)
      attributes.dup.tap do |message|
        message['action'] = action.to_i if attributes[:action]
        message['patches'] = patches.as_json if attributes[:patches]
        %w(version annotations).each do |name|
          value = attributes[name.to_sym]
          message[name] = value.as_json if value.kind_of?(Ably::Modules::ModelCommon)
        end
      end.as_json.reject { |key, val| val.nil? }
    end

    # Decodes the message's data as {Ably::Modules::Encodeable#decode} does, and the data of
    # any patch operations per MPD4.
    #
    # @api private
    def decode(encoders, channel_options, &error_block)
      super.tap do
        if attributes[:patches]
          decoded = patches.decode_from_wire
          set_attributes_object(attributes.dup.tap { |message| message[:patches] = decoded })
        end
      end
    end

    # Applies +patch+, a message whose action is MESSAGE_PATCH, to +message+, returning a new
    # Message that represents +message+ with the patch applied: its action is MESSAGE_UPDATE,
    # its +data+, +encoding+ and +extras+ are patched, and its +version+ is the patch's. A
    # subscriber keeps a message up to date by applying each patch it receives for it in turn.
    # Neither message is mutated.
    #
    # @spec TM9
    #
    # @param message [Message] a MESSAGE_CREATE or MESSAGE_UPDATE received from Ably, or the result
    #   of an earlier +apply_patch+
    # @param patch [Message] a message whose action is MESSAGE_PATCH, with the same serial
    #
    # @return [Message]
    #
    # @raise [Ably::Exceptions::InvalidRequest] code 40000 if +patch+ is not a MESSAGE_PATCH or is
    #   for another message; code 40013 if any of its operations can't be applied
    #
    def self.apply_patch(message, patch)
      MessagePatchApplier.apply(message, patch)
    end

    def to_json(*args)
      as_json(*args).tap do |message|
        decode_binary_data_before_to_json message
      end.to_json
    end

    # The size is the sum over name, data, clientId, and extras in bytes (TO3l8a)
    #
    def size
      %w(name data client_id extras).map do |attr|
        if (value = attributes[attr.to_sym]).is_a?(String)
          value.bytesize
        elsif value.nil?
          0
        else
          value.to_json.bytesize
        end
      end.sum
    end

    # Assign this message to a ProtocolMessage before delivery to the Ably system
    # @api private
    def assign_to_protocol_message(protocol_message)
      @protocol_message = protocol_message
    end

    # True if this message is assigned to a ProtocolMessage for delivery to Ably, or received from Ably
    #
    # @return [Boolean]
    #
    # @api private
    def assigned_to_protocol_message?
      !!@protocol_message
    end

    # The optional ProtocolMessage this message is assigned to.  If ProtocolMessage is nil, an error will be raised.
    #
    # @return [Ably::Models::ProtocolMessage]
    #
    # @api private
    def protocol_message
      raise RuntimeError, 'Message is not yet published with a ProtocolMessage. ProtocolMessage is nil' if @protocol_message.nil?
      @protocol_message
    end

    # Contains any arbitrary key value pairs which may also contain other primitive JSON types, JSON-encodable objects or JSON-encodable arrays.
    # The extras field is provided to contain message metadata and/or ancillary payloads in support of specific functionality, e.g. push
    # 1.2 adds the delta extension which is of type DeltaExtras, and the headers extension, which contains arbitrary string->string key-value pairs,
    # settable at publish time. Unless otherwise specified, the client library should not attempt to do any filtering or validation of the extras
    # field itself, but should treat it opaquely, encoding it and passing it to realtime unaltered.
    # @api private
    def extras
      attributes[:extras].tap do |val|
        unless val.kind_of?(IdiomaticRubyWrapper) || val.kind_of?(Array) || val.kind_of?(Hash) || val.nil?
          raise ArgumentError, "extras contains an unsupported type #{val.class}"
        end
      end
    end

    # Delta extras extension (TM2i)
    #
    # @return [DeltaExtras, nil]
    #
    # @api private
    def delta_extras
      return nil if attributes[:extras][:delta].nil?
      @delta_extras ||= DeltaExtras.new(attributes[:extras][:delta]).freeze
    end

    def protocol_message_index
      protocol_message.messages.map(&:object_id).index(self.object_id)
    end

    private
    def raw_hash_object
      @raw_hash_object
    end

    def set_attributes_object(new_attributes)
      @patches = @version = @annotations = nil
      @attributes = IdiomaticRubyWrapper(new_attributes.clone, stop_at: [:data, :extras, :version, :patches, :annotations])
    end

    # The timestamp in milliseconds, from the message or its ProtocolMessage, without raising
    # when it has neither.
    def timestamp_ms
      return attributes[:timestamp] if attributes[:timestamp].kind_of?(Numeric)
      return nil unless assigned_to_protocol_message? && protocol_message.timestamp
      as_since_epoch(protocol_message.timestamp)
    end

    def logger
      return @logger if @logger
      protocol_message.logger if protocol_message
    end
  end
end
