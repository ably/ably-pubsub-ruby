# frozen_string_literal: true

require 'base64'
require 'faraday'
require 'json'
require 'securerandom'

module UTS
  # The +x-ably-clientType+ claim every JWT an integration test generates carries. The
  # clients under test come from the server package, which declares the server side, and
  # Ably refuses a declared server on a token without the claim with 40167. The
  # specifications don't allow for this yet: ably/specification#617.
  SDK_CLIENT_TYPE = 'server'

  # The sandbox app the integration specifications provision in BEFORE ALL TESTS.
  #
  # One app serves the whole run: it is created the first time a test asks for it, from
  # ably-common's test-resources/test-app-setup.json (the file the specifications'
  # +app_config.keys[i]+ indices refer to), and deleted when the suite ends. Provisioning
  # goes over plain Faraday rather than the library, so a library that cannot form a
  # request fails a test instead of looking like a broken fixture.
  class Sandbox
    SETUP_PATH = File.expand_path('../../../core/lib/submodules/ably-common/test-resources/test-app-setup.json', __dir__)
    SETUP = JSON.parse(File.read(SETUP_PATH))

    Key = Struct.new(:key_str, :key_name, :key_secret, :capability, keyword_init: true)

    class << self
      def instance
        @mutex ||= Mutex.new
        @mutex.synchronize { @instance ||= new.tap(&:create) }
      end

      def created?
        !@instance.nil?
      end

      def delete
        @instance&.delete
        @instance = nil
      end

      # The +:endpoint+ client option for the sandbox; ABLY_ENDPOINT overrides it.
      def endpoint
        ENV['ABLY_ENDPOINT'] || 'nonprod:sandbox'
      end

      def base_url
        "https://#{Ably::Internal.primary_domain(endpoint)}"
      end
    end

    attr_reader :app_id, :keys

    # The specifications' +app_config.keys[i]+: +keys[0]+ has full access, +keys[1]+ the
    # push and per-namespace capabilities, +keys[2]+ the per-channel ones, +keys[3]+
    # subscribe only, +keys[4]+ issues revocable tokens.
    def key(index)
      keys.fetch(index)
    end

    # The full-access key string, the specifications' +api_key+.
    def key_str
      key(0).key_str
    end

    # The cipher the +persisted:presence_fixtures+ channel's encrypted member was written with.
    def cipher
      SETUP.fetch('cipher')
    end

    def create
      response = Faraday.post("#{self.class.base_url}/apps", SETUP.fetch('post_apps').to_json,
                              'Content-Type' => 'application/json', 'Accept' => 'application/json')
      raise "Could not create the sandbox app: #{response.status} #{response.body}" unless response.success?

      attributes = JSON.parse(response.body)
      @app_id = attributes.fetch('appId')
      @keys = attributes.fetch('keys').map do |key|
        Key.new(key_str: key.fetch('keyStr'), key_name: key.fetch('keyName'),
                key_secret: key.fetch('keySecret'), capability: key['capability'])
      end
    end

    # Best effort: a sandbox app expires on its own.
    def delete
      Faraday.delete("#{self.class.base_url}/apps/#{app_id}", nil,
                     'Authorization' => "Basic #{Base64.strict_encode64(key_str)}")
    rescue StandardError => e
      warn "Could not delete sandbox app #{app_id}: #{e.message}"
    end
  end

  module Helpers
    # The sandbox app, provisioned on first use: a specification's +app_config+.
    def sandbox
      Sandbox.instance
    end

    # A REST client against the sandbox: +Rest(ClientOptions(key: api_key, endpoint: "nonprod:sandbox"))+.
    # Pass +key+ as the first argument, or other credentials (+token+, +auth_callback+,
    # +auth_url+) as options.
    def sandbox_rest_client(key = nil, **options)
      options = { key: key }.merge(options) if key
      options = { log_level: Realtime.log_level }.merge(options) unless options.key?(:logger) || options.key?(:log_level)
      Ably::PubSub::Server.create_http_client({ endpoint: Sandbox.endpoint }.merge(options))
    end

    # A name unique to this run, for channels and client ids.
    def random_id
      SecureRandom.hex(8)
    end

    # The specifications' +poll_until(condition, interval: 500ms, timeout: 10s)+ in an
    # integration test, where time is the wall clock. Returns the block's first truthy
    # value. An error the block raises fails the poll at once; see {#poll_until_success}.
    def poll_until(description = 'condition', interval: 0.5, timeout: 10)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      loop do
        result = yield
        return result if result
        raise "Timed out after #{timeout}s waiting for #{description}" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

        sleep interval
      end
    end

    # The specifications' +poll_until_success(condition)+: as {#poll_until}, but an error
    # the block raises means "not ready yet". At the deadline the last error is raised.
    def poll_until_success(description = 'condition', interval: 0.5, timeout: 10)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      last_error = nil
      loop do
        begin
          result = yield
          return result if result
        rescue StandardError => e
          last_error = e
        end
        if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
          raise last_error if last_error

          raise "Timed out after #{timeout}s waiting for #{description}"
        end

        sleep interval
      end
    end
  end

  # Class-level helpers for example groups.
  module GroupHelpers
    # Runs the enclosed examples once per protocol, for a specification with a
    # +## Protocol Variants+ section. Inside, +use_binary_protocol+ is true or false.
    def with_protocol_variants(&block)
      { 'json' => false, 'msgpack' => true }.each do |name, binary|
        context("with the #{name} protocol") do
          let(:use_binary_protocol) { binary }
          class_exec(&block)
        end
      end
    end
  end
end
