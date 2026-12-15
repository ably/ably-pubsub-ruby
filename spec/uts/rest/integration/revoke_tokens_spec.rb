# frozen_string_literal: true

# Derived from uts/rest/integration/revoke_tokens.md in ably/specification.
#
# Spec points: RSA17, RSA17b, RSA17c, RSA17d, RSA17e, RSA17f, RSA17g, TRS2, TRF2

require 'uts/uts_helper'
require 'base64'
require 'json'
require 'openssl'

RSpec.describe 'UTS rest/integration/revoke_tokens' do
  revoke_tokens_unimplemented = 'RSA17: Auth#revoke_tokens is not implemented'

  # The specifications' Realtime client, used here to observe a revocation. The library's
  # realtime client runs on EventMachine, so the reactor runs on a background thread for
  # the test and each AWAIT waits for an operation's deferrable.
  def realtime_client(**options)
    require 'eventmachine'
    unless EM.reactor_running?
      @reactor_thread = Thread.new { EM.run }
      Thread.pass until EM.reactor_running?
    end
    on_reactor do
      Ably::PubSub::Server.create_realtime_client({ endpoint: UTS::Sandbox.endpoint, log_level: :none }.merge(options))
    end
  end

  # Runs the block on the reactor and returns its value.
  def on_reactor(timeout: 15, &block)
    await_realtime('reactor', timeout: timeout) do
      EM::DefaultDeferrable.new.tap { |deferrable| deferrable.succeed(block.call) }
    end
  end

  # AWAIT for a realtime operation: runs the block on the reactor and waits, on the wall
  # clock, for the deferrable it returns.
  def await_realtime(description, timeout: 15)
    queue = Queue.new
    EM.schedule do
      deferrable = yield
      deferrable.callback { |*args| queue << [:ok, args.first] }
      deferrable.errback { |error| queue << [:error, error] }
    rescue StandardError => e
      queue << [:error, e]
    end
    result = queue.pop(timeout: timeout)
    raise "Timed out after #{timeout}s waiting for #{description}" unless result

    status, value = result
    if status == :error
      raise value if value.is_a?(Exception)

      detail = value.respond_to?(:reason) && value.reason ? value.reason : value
      raise "#{description} failed: #{detail.respond_to?(:message) ? detail.message : detail.inspect}"
    end

    value
  end

  after do
    if @reactor_thread
      EM.stop if EM.reactor_running?
      @reactor_thread.join(5)
    end
  end

  # AWAIT realtime_client.connection.once("connected"), failing with the connection's
  # error reason when it does not connect.
  def await_connected(realtime)
    await_realtime('connected') { realtime.connection.connect }
  rescue RuntimeError
    raise "Realtime connection failed: #{on_reactor { realtime.connection.error_reason }&.message}"
  end

  # The specification's +realtime_client.connection.once("disconnected")+, registered
  # now; +pop+ the returned queue to await the state change.
  def once_disconnected(realtime)
    queue = Queue.new
    on_reactor { realtime.connection.once(:disconnected) { |state_change| queue << state_change } }
    queue
  end

  def await_state_change(queue, description, timeout: 15)
    queue.pop(timeout: timeout) || raise("Timed out after #{timeout}s waiting for #{description}")
  end

  let(:revocable_key) { sandbox.key(4).key_str }

  # UTS: rest/integration/RSA17g/revoke-token-prevents-use-0
  it 'RSA17g, RSA17b, RSA17c, TRS2 - Token revocation prevents subsequent use', deviation: revoke_tokens_unimplemented do
    client_id = "revoke-client-#{random_id}"

    key_client = sandbox_rest_client(revocable_key, use_binary_protocol: false)
    # UTS SPEC ERROR: the specification connects on an Ably Token from requestToken(),
    # which can't carry the x-ably-clientType claim, so the server package's connection is
    # refused with 40167. A JWT signed with the revocable key, carrying the clientId and
    # the claim, is used instead. Raised as ably/specification#617.
    jwt = generate_jwt(key_name: revocable_key.split(':').first, key_secret: revocable_key.split(':').last,
                       ttl: 3_600_000, client_id: client_id, client_type: UTS::SDK_CLIENT_TYPE)

    realtime = realtime_client(token: jwt, use_binary_protocol: false)
    await_connected(realtime)

    disconnected = once_disconnected(realtime)

    revoke_result = key_client.auth.revoke_tokens([
      Ably::Models::TokenRevocationTargetSpecifier.new(type: 'clientId', value: client_id)
    ])

    expect(revoke_result.success_count).to eq(1)
    expect(revoke_result.failure_count).to eq(0)
    expect(revoke_result.results.length).to eq(1)
    success = revoke_result.results[0]
    expect(success).to be_a(Ably::Models::TokenRevocationSuccessResult)
    expect(success.target).to eq("clientId:#{client_id}")
    # UTS SPEC ERROR: the specification asserts numbers; TRS2b/TRS2c type both as Time.
    # Raised as ably/specification#611.
    expect(success.issued_before).to be_a(Time)
    expect(success.applies_at).to be_a(Time)

    state_change = await_state_change(disconnected, 'disconnected')
    expect(state_change.reason.code).to eq(40141)
  end

  # UTS: rest/integration/RSA17d/token-auth-revoke-rejected-0
  it 'RSA17d - Token auth client rejected', deviation: revoke_tokens_unimplemented do
    jwt = generate_jwt(key_name: revocable_key.split(':').first, key_secret: revocable_key.split(':').last, ttl: 3_600_000,
                       client_type: UTS::SDK_CLIENT_TYPE)

    token_rest = sandbox_rest_client(token: jwt, use_binary_protocol: false)

    expect {
      token_rest.auth.revoke_tokens([
        Ably::Models::TokenRevocationTargetSpecifier.new(type: 'clientId', value: 'anyone')
      ])
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40162)
      expect(error.status).to eq(401)
    }
  end

  # UTS: rest/integration/RSA17e/issued-before-reauth-margin-0
  it 'RSA17e, RSA17f - issuedBefore and allowReauthMargin', deviation: revoke_tokens_unimplemented do
    client_id = "revoke-margin-client-#{random_id}"
    key_client = sandbox_rest_client(revocable_key, use_binary_protocol: false)

    server_time = (key_client.time.to_f * 1000).round
    issued_before = server_time - (20 * 60 * 1000)

    revoke_result = key_client.auth.revoke_tokens(
      [Ably::Models::TokenRevocationTargetSpecifier.new(type: 'clientId', value: client_id)],
      issued_before: issued_before, allow_reauth_margin: true
    )

    expect(revoke_result.success_count).to eq(1)
    expect(revoke_result.results.length).to eq(1)
    expect(revoke_result.results[0].issued_before).to eq(issued_before)
    expect(revoke_result.results[0].applies_at).to be > server_time + (30 * 1000)
  end

  # UTS: rest/integration/RSA17c/mixed-success-failure-0
  it 'RSA17c, TRF2 - Mixed success and failure (invalid specifier type)', deviation: revoke_tokens_unimplemented do
    client_id = "revoke-mixed-client-#{random_id}"

    key_client = sandbox_rest_client(revocable_key, use_binary_protocol: false)
    # UTS SPEC ERROR: the specification connects on an Ably Token from requestToken(),
    # which can't carry the x-ably-clientType claim, so the server package's connection is
    # refused with 40167. A JWT signed with the revocable key, carrying the clientId and
    # the claim, is used instead. Raised as ably/specification#617.
    jwt = generate_jwt(key_name: revocable_key.split(':').first, key_secret: revocable_key.split(':').last,
                       ttl: 3_600_000, client_id: client_id, client_type: UTS::SDK_CLIENT_TYPE)

    realtime = realtime_client(token: jwt, use_binary_protocol: false)
    await_connected(realtime)

    disconnected = once_disconnected(realtime)

    revoke_result = key_client.auth.revoke_tokens([
      Ably::Models::TokenRevocationTargetSpecifier.new(type: 'clientId', value: client_id),
      Ably::Models::TokenRevocationTargetSpecifier.new(type: 'invalidType', value: 'abc')
    ])

    expect(revoke_result.success_count).to eq(1)
    expect(revoke_result.failure_count).to eq(1)
    expect(revoke_result.results.length).to eq(2)

    success = revoke_result.results[0]
    expect(success).to be_a(Ably::Models::TokenRevocationSuccessResult)
    expect(success.target).to eq("clientId:#{client_id}")
    # UTS SPEC ERROR: the specification asserts numbers; TRS2b/TRS2c type both as Time.
    # Raised as ably/specification#611.
    expect(success.issued_before).to be_a(Time)
    expect(success.applies_at).to be_a(Time)

    failure = revoke_result.results[1]
    expect(failure).to be_a(Ably::Models::TokenRevocationFailureResult)
    expect(failure.target).to eq('invalidType:abc')
    expect(failure.error).to be_a(Ably::Models::ErrorInfo)
    expect(failure.error.status_code).to eq(400)

    state_change = await_state_change(disconnected, 'disconnected')
    expect(state_change.reason.code).to eq(40141)
  end
end
