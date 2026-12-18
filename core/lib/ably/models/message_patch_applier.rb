require 'json'

module Ably::Models
  # Applies a MESSAGE_PATCH to a message, with the same result as Ably. See {Message.apply_patch}.
  #
  # A message's +data+ is either decoded JSON (a Hash or Array), or JSON text in a String. An
  # operation with a path follows it through decoded values, copying each Hash and Array on
  # the path so the message is never mutated; JSON text is parsed, patched the same way, and
  # written back as JSON text (TM9f5 allows this).
  #
  # @spec TM9
  # @api private
  module MessagePatchApplier
    extend self

    END_OF_ARRAY = '-'.freeze
    OPERATIONS = %w(set append remove).freeze
    ARRAY_INDEX = /\A(0|[1-9][0-9]*)\z/

    # An operation that can't be applied (TM9e). The reason becomes part of the 40013 error.
    class Rejected < StandardError; end
    private_constant :Rejected

    # @param message [Message] the message to patch
    # @param patch [Message] a message whose action is MESSAGE_PATCH
    # @return [Message] a new message
    # @raise [Ably::Exceptions::InvalidRequest] 40000 for a patch that isn't one, or is for
    #   another message; 40013 for an operation that can't be applied
    def apply(message, patch)
      unless patch.action == Message::ACTION.MessagePatch # TM9a
        raise bad_request("unable to apply a message with action #{patch.action ? patch.action.to_sym : 'nil'} as a patch; only a MESSAGE_PATCH can be applied")
      end
      unless message.serial == patch.serial # TM9b
        raise bad_request("unable to apply a patch for message #{patch.serial.inspect} to message #{message.serial.inspect}")
      end

      patches = patch.patches
      data, encoding = apply_data_operations(message.data, message.encoding, (patches && patches.data) || [])
      extras = apply_extras_operations(message.extras, patches && patches.extras)

      build_result(message, patch, data, encoding, extras)
    end

    private

    # TM9f
    def apply_data_operations(data, encoding, operations)
      operations.each_with_index do |operation, index|
        begin
          data, encoding = apply_data_operation(data, encoding, operation)
        rescue Rejected => e
          raise invalid_patch("unable to apply data patch operation #{index} (#{operation.op} at #{operation.path.to_s.inspect}): #{e.message}")
        end
      end
      [data, encoding]
    end

    def apply_data_operation(data, encoding, operation)
      unless OPERATIONS.include?(operation.op) # TM9f1
        raise Rejected, "unknown operation #{operation.op.inspect}"
      end
      if operation.op == 'set' && !operation.has_data?
        raise Rejected, 'a set operation requires data'
      end

      if operation.op == 'set' && blank?(operation.path) # TM9f2a
        return [parse_json_value(operation.data), nil] if operation.encoding == 'json'
        return [operation.data, operation.encoding]
      end

      unless blank?(operation.encoding) || operation.encoding == 'json' # TM9f1
        raise Rejected, "its data has the encoding #{operation.encoding.inspect}; only json is supported"
      end

      if blank?(operation.path)
        [apply_to_whole(data, encoding, operation), nil]
      else
        [apply_at_path(data, operation), encoding]
      end
    end

    # TM9f2b-d
    def apply_to_whole(data, encoding, operation)
      if operation.op == 'remove'
        raise Rejected, 'a remove operation requires a path'
      end
      unless blank?(operation.encoding)
        raise Rejected, 'an append operation requires data that is a string or binary, not a JSON value'
      end

      return operation.data if data.nil? && operation.data.kind_of?(String)
      if blank?(encoding)
        return data + operation.data if text?(data) && text?(operation.data)
        return data + operation.data if binary?(data) && binary?(operation.data)
      end

      raise Rejected, 'an append operation without a path requires the message data and the operation data to both be strings, or both binary'
    end

    # TM9f3
    def apply_at_path(data, operation)
      raise Rejected, 'an operation with a path requires data that is not binary' if binary?(operation.data) # TM9f3i

      if text?(data)
        apply_to_text(data, operation)
      elsif container?(data)
        apply_to_value(data, operation)
      else
        raise Rejected, 'an operation with a path requires the message data to be a JSON object or array'
      end
    end

    # TM9f5
    def apply_to_text(text, operation)
      value = begin
        ::JSON.parse(text)
      rescue ::JSON::JSONError, EncodingError
        raise Rejected, 'the message data is not valid JSON' # TM9f5c
      end
      unless container?(value)
        raise Rejected, 'an operation with a path requires the message data to be a JSON object or array'
      end

      begin
        # TM9f5d: Ruby's JSON generator writes strings as Ably does
        ::JSON.generate(apply_to_value(value, operation))
      rescue ::JSON::JSONError, EncodingError => e
        raise Rejected, "the result cannot be written as JSON text: #{e.message}"
      end
    end

    # TM9f3, TM9f4: returns a new root, copying each Hash and Array on the path
    def apply_to_value(root, operation)
      path = operation.path
      tokens = parse_pointer(path)
      last = tokens.pop

      new_root = root.dup
      target = new_root
      tokens.each do |token|
        key = existing_reference(target, token, path) # TM9f3b
        child = target[key]
        unless container?(child) # TM9f3c
          raise Rejected, "the parent of path #{path.inspect} is not an object or array"
        end
        child = child.dup
        target[key] = child
        target = child
      end

      if target.kind_of?(Array)
        apply_to_array(target, last, operation)
      else
        apply_to_object(target, last, operation)
      end
      new_root
    end

    # TM9f3e-g, with an Array as the parent
    def apply_to_array(array, token, operation)
      if token == END_OF_ARRAY
        raise Rejected, "\"-\" can only be used to set a new array element" unless operation.op == 'set'
        array << operation_value(operation)
        return
      end

      index = existing_reference(array, token, operation.path)
      case operation.op
      when 'set'
        array[index] = operation_value(operation)
      when 'append'
        array[index] = append_string(array[index], operation)
      when 'remove'
        array.delete_at(index)
      end
    end

    # TM9f3d, TM9f3f, TM9f3g, with a Hash as the parent
    def apply_to_object(object, token, operation)
      case operation.op
      when 'set'
        object[token] = operation_value(operation)
      when 'append'
        key = existing_reference(object, token, operation.path)
        object[key] = append_string(object[key], operation)
      when 'remove'
        key = existing_reference(object, token, operation.path)
        object.delete(key)
      end
    end

    # The key or index that +token+ references in +container+, which must exist (TM9f3b)
    def existing_reference(container, token, path)
      if container.kind_of?(Array)
        index = token =~ ARRAY_INDEX ? token.to_i : nil
        return index if index && index < container.length
      elsif container.has_key?(token)
        return token
      end
      raise Rejected, "path #{path.inspect} does not exist in the message data"
    end

    # TM9f3a: the reference tokens of a JSON Pointer, unescaped
    def parse_pointer(path)
      unless path.kind_of?(String) && path.start_with?('/') && path !~ /~(?![01])/
        raise Rejected, "invalid path #{path.inspect}; a path must be a JSON Pointer, such as /content/0/text"
      end
      path[1..-1].split('/', -1).map { |token| token.gsub('~1', '/').gsub('~0', '~') }
    end

    # TM9f3h
    def operation_value(operation)
      operation.encoding == 'json' ? parse_json_value(operation.data) : operation.data
    end

    def parse_json_value(text)
      raise Rejected, 'an operation with the encoding json requires data that is JSON text' unless text.kind_of?(String)
      ::JSON.parse(text)
    rescue ::JSON::JSONError, EncodingError
      raise Rejected, 'its data is not valid JSON'
    end

    # TM9f3f
    def append_string(value, operation)
      raise Rejected, 'the value at the path is not a string' unless text?(value)
      unless text?(operation.data) && blank?(operation.encoding)
        raise Rejected, 'an append operation with a path requires data that is a string'
      end
      value + operation.data
    end

    # TM9g
    def apply_extras_operations(extras, operations)
      return extras if operations.nil?

      extras = apply_header_operations(extras, operations.headers || [])
      extras = apply_user_claim_operation(extras, operations.user_claim)
      apply_privileged_operation(extras, operations.privileged)
    end

    # TM9g1
    def apply_header_operations(extras, operations)
      return extras if operations.empty?

      headers_key = existing_key(extras, 'headers')
      headers = extras && extras[headers_key].kind_of?(Hash) ? extras[headers_key].dup : {}
      operations.each_with_index do |operation, index|
        case operation.op
        when 'set'
          headers[operation.key] = operation.value
        when 'remove'
          unless headers.has_key?(operation.key)
            raise invalid_patch("unable to apply header patch operation #{index} (remove of #{operation.key.inspect}): the header does not exist")
          end
          headers.delete(operation.key)
        else
          raise invalid_patch("unable to apply header patch operation #{index}: unknown operation #{operation.op.inspect}")
        end
      end
      (extras ? extras.dup : {}).tap { |result| result[headers_key] = headers }
    end

    # TM9g2, TM9g4
    def apply_user_claim_operation(extras, operation)
      return extras if operation.nil?

      rest = without_key(extras, 'userClaim')
      case operation.op
      when 'set'
        rest.merge('userClaim' => operation.value)
      when 'remove'
        rest.empty? ? nil : rest
      else
        raise invalid_patch("unable to apply the userClaim patch operation: unknown operation #{operation.op.inspect}")
      end
    end

    # TM9g3, TM9g4
    def apply_privileged_operation(extras, operation)
      return extras if operation.nil?
      unless operation.op == 'remove'
        raise invalid_patch("unable to apply the privileged patch operation: unknown operation #{operation.op.inspect}")
      end

      rest = without_key(extras, 'privileged')
      rest.empty? ? nil : rest
    end

    # TM9d
    def build_result(message, patch, data, encoding, extras)
      attributes = message.attributes.dup
      materialize_protocol_message_fields(message, attributes)
      attributes[:action] = Message::ACTION.MessageUpdate.to_i
      attributes[:data] = data
      attributes[:encoding] = blank?(encoding) ? nil : encoding
      attributes[:extras] = extras
      attributes[:version] = patch.attributes[:version] || (patch.version && patch.version.as_json)
      Message.new(attributes.attributes)
    end

    # A message received over realtime may take its id, connectionId and timestamp from its
    # ProtocolMessage (TM2a, TM2c, TM2f); the result has none, so they're copied.
    def materialize_protocol_message_fields(message, attributes)
      return unless message.assigned_to_protocol_message?

      attributes[:id] = message.id if attributes[:id].nil? && message.protocol_message.id
      attributes[:connection_id] = message.connection_id if attributes[:connection_id].nil?
      if attributes[:timestamp].nil? && message.protocol_message.timestamp
        attributes[:timestamp] = as_since_epoch(message.protocol_message.timestamp)
      end
    end

    # The key under which +hash+ holds +name+, as a String or a Symbol; +name+ if it has neither
    def existing_key(hash, name)
      return name if hash.nil? || hash.has_key?(name)
      hash.has_key?(name.to_sym) ? name.to_sym : name
    end

    def without_key(hash, name)
      (hash || {}).reject { |key, _value| key.to_s == name }
    end

    def container?(value)
      value.kind_of?(Hash) || value.kind_of?(Array)
    end

    def text?(value)
      value.kind_of?(String) && value.encoding != ::Encoding::ASCII_8BIT
    end

    def binary?(value)
      value.kind_of?(String) && value.encoding == ::Encoding::ASCII_8BIT
    end

    def blank?(value)
      value.nil? || value == ''
    end

    def as_since_epoch(time)
      (time.to_f * 1000).round
    end

    def bad_request(reason)
      Ably::Exceptions::InvalidRequest.new(reason, 400, Ably::Exceptions::Codes::BAD_REQUEST)
    end

    def invalid_patch(reason)
      Ably::Exceptions::InvalidRequest.new(reason, 400, Ably::Exceptions::Codes::INVALID_MESSAGE_DATA_OR_ENCODING)
    end
  end
end
