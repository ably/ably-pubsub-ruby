module Ably::Models
  # Convert a version argument to a {MessageVersion} object
  #
  # @param version [MessageVersion, Hash, nil] A MessageVersion or a Hash of its wire attributes
  #
  # @return [MessageVersion, nil]
  #
  def self.MessageVersion(version)
    case version
    when MessageVersion, nil
      version
    else
      MessageVersion.new(version)
    end
  end

  # Information about the latest version of a message.
  #
  # @spec TM2s
  #
  class MessageVersion
    include Ably::Modules::ModelCommon

    # @param attributes [Hash] the wire attributes: serial, timestamp (milliseconds since the epoch),
    #   clientId, description and metadata
    #
    def initialize(attributes = {})
      @hash_object = IdiomaticRubyWrapper((attributes || {}).clone, stop_at: [:metadata])
      @hash_object.freeze
    end

    # An opaque string that identifies this version of the message.
    #
    # @spec TM2s1
    #
    # @return [String, nil]
    #
    def serial
      attributes[:serial]
    end

    # When this version was created.
    #
    # @spec TM2s2
    #
    # @return [Time, nil]
    #
    def timestamp
      as_time_from_epoch(attributes[:timestamp]) if attributes[:timestamp]
    end

    # The client ID of the client that created this version.
    #
    # @spec TM2s3
    #
    # @return [String, nil]
    #
    def client_id
      attributes[:client_id]
    end

    # A description of the change that created this version.
    #
    # @spec TM2s4
    #
    # @return [String, nil]
    #
    def description
      attributes[:description]
    end

    # Arbitrary metadata about the change that created this version.
    #
    # @spec TM2s5
    #
    # @return [Hash, nil]
    #
    def metadata
      attributes[:metadata]
    end

    def attributes
      @hash_object
    end
  end
end
