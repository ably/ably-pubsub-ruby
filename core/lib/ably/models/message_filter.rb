module Ably::Models
  # Criteria a message must meet to be delivered to a listener subscribed with this filter.
  # Every criterion given must be met (RTL22c); a criterion left nil is not checked.
  #
  # @example
  #   filter = Ably::Models::MessageFilter.new(name: 'comment', ref_type: 'com.example.reply')
  #   channel.subscribe(filter) { |message| ... }
  #
  # @spec MFI1, MFI2, RTL22
  #
  class MessageFilter
    # @param name [String, nil] the message +name+ must equal this (MFI2d)
    # @param ref_timeserial [String, nil] the message's +extras.ref.timeserial+ must equal this (MFI2b)
    # @param ref_type [String, nil] the message's +extras.ref.type+ must equal this (MFI2c)
    # @param is_ref [Boolean, nil] true: the message must have an +extras.ref+; false: it must
    #   not (MFI2a, RTL22b)
    # @param client_id [String, nil] the message +client_id+ must equal this (MFI2e)
    #
    def initialize(name: nil, ref_timeserial: nil, ref_type: nil, is_ref: nil, client_id: nil)
      @name = name
      @ref_timeserial = ref_timeserial
      @ref_type = ref_type
      @is_ref = is_ref
      @client_id = client_id
      freeze
    end

    # @spec MFI2d
    # @return [String, nil]
    attr_reader :name

    # @spec MFI2b
    # @return [String, nil]
    attr_reader :ref_timeserial

    # @spec MFI2c
    # @return [String, nil]
    attr_reader :ref_type

    # @spec MFI2a
    # @return [Boolean, nil]
    attr_reader :is_ref

    # @spec MFI2e
    # @return [String, nil]
    attr_reader :client_id

    # True if +message+ meets every criterion of this filter.
    #
    # @spec RTL22a, RTL22b, RTL22c
    #
    # @param message [Ably::Models::Message]
    #
    # @return [Boolean]
    #
    def matches?(message)
      return false if !name.nil? && message.name != name
      return false if !client_id.nil? && message.client_id != client_id

      ref = reference_extras(message)
      return false if !is_ref.nil? && is_ref != !ref.nil?
      return false if !ref_timeserial.nil? && (ref.nil? || value_of(ref, 'timeserial') != ref_timeserial)
      return false if !ref_type.nil? && (ref.nil? || value_of(ref, 'type') != ref_type)

      true
    end

    def ==(other)
      other.kind_of?(MessageFilter) && to_h == other.to_h
    end
    alias_method :eql?, :==

    def hash
      to_h.hash
    end

    # @return [Hash] the criteria given, by their Ruby names
    def to_h
      {
        name: name,
        ref_timeserial: ref_timeserial,
        ref_type: ref_type,
        is_ref: is_ref,
        client_id: client_id
      }.reject { |_key, value| value.nil? }
    end

    def to_s
      "<#{self.class.name}: #{to_h.map { |key, value| "#{key}=#{value.inspect}" }.join(', ')}>"
    end

    private

    # The message's +extras.ref+, or nil if it has none
    def reference_extras(message)
      extras = message.extras
      return nil unless extras.respond_to?(:[]) && !extras.kind_of?(Array)
      value_of(extras, 'ref')
    end

    def value_of(hash, key)
      return nil unless hash.respond_to?(:has_key?)
      return hash[key] if hash.has_key?(key)
      hash[key.to_sym] if hash.has_key?(key.to_sym)
    end
  end
end
