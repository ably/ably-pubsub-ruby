require 'json'

module Ably
  module PubSub
    module Realtime
      # The state a recovery key carries (RTN16g): the connection key, the next msgSerial and
      # each attached channel's channelSerial. Serialised as JSON with camelCase keys, as
      # ably-js does; keys from 2.x, in snake_case, are still read.
      #
      # @api private
      class RecoveryKeyContext
        attr_reader :connection_key, :msg_serial, :channel_serials

        def initialize(connection_key, msg_serial, channel_serials)
          @connection_key = connection_key
          @msg_serial = msg_serial
          @channel_serials = channel_serials || {}
        end

        def to_json(*_args)
          { 'connectionKey' => connection_key, 'msgSerial' => msg_serial, 'channelSerials' => channel_serials }.to_json
        end

        # Returns nil, after logging, if +json+ is not a valid recovery key (RTN16f1).
        def self.from_json(json, logger = nil)
          data = JSON.parse(json)
          raise ArgumentError, 'not an object' unless data.is_a?(Hash)

          new(
            data.fetch('connectionKey') { data['connection_key'] },
            data.fetch('msgSerial') { data['msg_serial'] },
            data.fetch('channelSerials') { data['channel_serials'] }
          )
        rescue StandardError => e
          logger&.warn { "Unable to decode recovery key: #{e.message}" }
          nil
        end
      end
    end
  end
end
