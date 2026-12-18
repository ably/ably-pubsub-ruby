module Ably::Models
  # Contains a page of results for message or presence history, stats, or REST presence requests.
  # A PaginatedResult response from a REST API paginated query is also accompanied by metadata
  # that indicates the relative queries available to the PaginatedResult object.
  #
  class PaginatedResult

    # Contains the current page of results; for example, an array of {Ably::Models::Message} or {Ably::Models::PresenceMessage} objects
    # for a channel history request.
    #
    # @spec TG3
    #
    # @return [Array]
    #
    attr_reader :items

    # @param [Faraday::Response] http_response Initial HTTP response from an Ably request to a paged resource
    # @param [String] base_url Base URL for request that generated the http_response so that subsequent paged requests can be made
    # @param [Client] client {Ably::Client} used to make the request to Ably
    # @param [Hash] options Options for this paged resource
    # @option options [Symbol,String] :coerce_into symbol or string representing class that should be used to create each item in the PaginatedResult
    #
    # @yield [Object] block will be called for each resource object for the current page.  This is a useful way to apply a transformation to any page resources after they are retrieved
    #
    # @return [PaginatedResult]
    #
    def initialize(http_response, base_url, client, options = {}, &each_block)
      @http_response = http_response
      @client        = client
      @base_url      = "#{base_url.gsub(%r{/[^/]*$}, '')}/"
      @coerce_into   = options[:coerce_into]
      @raw_body      = http_response.body
      @each_block    = each_block

      @items = http_response.body
      if @items.nil? || @items.to_s.strip.empty?
        @items = []
      end
      @items = [@items] if @items.kind_of?(Hash)

      @items = coerce_items_into(items, @coerce_into) if @coerce_into
      @items = items.map { |item| yield item } if block_given?
    end

    # Returns a new PaginatedResult for the first page of results.
    #
    # @spec TG5
    #
    # @return [PaginatedResult, nil]
    #
    def first
      return nil unless supports_pagination?
      PaginatedResult.new(client.get(pagination_url('first')), base_url, client, pagination_options, &each_block)
    end

    # Retrieve the next page of results.
    #
    # @spec TG4
    #
    # @return [PaginatedResult, nil]
    #
    def next
      return nil unless has_next?
      PaginatedResult.new(client.get(pagination_url('next')), base_url, client, pagination_options, &each_block)
    end

    # Returns true if this page is the last page and returns false if there are more pages available by calling next available.
    #
    # @spec TG7
    #
    # @return [Boolean]
    #
    def last?
      !supports_pagination? ||
        pagination_header('next').nil?
    end

    # Returns true if there are more pages available by calling next and returns false if this page is the last page available.
    #
    # @spec TG6
    #
    # @return [Boolean]
    #
    def has_next?
      supports_pagination? && !last?
    end

    # True if the HTTP response supports paging with the expected LINK HTTP headers
    #
    # @return [Boolean]
    #
    def supports_pagination?
      !pagination_headers.empty?
    end

    def inspect
      <<-EOF.gsub(/^        /, '')
        #<#{self.class.name}:#{self.object_id}
         @base_url="#{base_url}",
         @last?=#{!!last?},
         @has_next?=#{!!has_next?},
         @items=
           #{items.map { |item| item.inspect }.join(",\n           ") }
        >
      EOF
    end

    private
    def http_response
      @http_response
    end

    def base_url
      @base_url
    end

    def client
      @client
    end

    def coerce_into
      @coerce_into
    end

    def raw_body
      @raw_body
    end

    def each_block
      @each_block
    end

    def coerce_items_into(items, type_string)
      items.map do |item|
        @coerce_into.split('::').inject(Kernel) do |base, klass_name|
          base.public_send(:const_get, klass_name)
        end.new(item)
      end
    end

    def pagination_headers
      link_regex = %r{<(?<url>[^>]+)>; rel="(?<rel>[^"]+)"}
      @pagination_headers ||= begin
        # All `Link:` headers are concatenated by Faraday into a comma separated list
        # Finding matching `<url>; rel="rel"` pairs
        link_headers = http_response.headers['link'] || ''
        link_headers.scan(link_regex).each_with_object({}) do |val_array, hash|
          url, rel = val_array
          hash[rel] = url
        end
      end
    end

    def pagination_header(id)
      pagination_headers[id]
    end

    def pagination_url(id)
      raise Ably::Exceptions::PageMissing, "Paging header link #{id} does not exist" unless pagination_header(id)

      if pagination_header(id).match(%r{^\./})
        "#{base_url}#{pagination_header(id)[2..-1]}"
      else
        pagination_header[id]
      end
    end

    def pagination_options
      {
        coerce_into: coerce_into
      }
    end
  end
end
