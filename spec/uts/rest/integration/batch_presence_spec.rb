# frozen_string_literal: true

# Derived from uts/rest/integration/batch_presence.md in ably/specification.
#
# Spec points: RSC24, BGR2, BGR2b1, BGR2b2, BGF2

require 'uts/uts_helper'

RSpec.describe 'UTS rest/integration/batch_presence' do
  batch_presence_unimplemented = 'RSC24: Rest#batch_presence is not implemented'

  # The specifications' Realtime client, used here to enter presence members. The
  # library's realtime client runs on EventMachine, so the reactor runs on a background
  # thread for the test and each AWAIT waits for an operation's deferrable.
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

  # A connected realtime client on the full-access key: the specifications'
  # +realtime.connect()+ then +AWAIT_STATE connected+.
  def connected_realtime
    realtime = realtime_client(key: sandbox.key_str, use_binary_protocol: use_binary_protocol)
    begin
      await_realtime('connected') { realtime.connect }
    rescue RuntimeError
      raise "Realtime connection failed: #{on_reactor { realtime.connection.error_reason }&.message}"
    end
    realtime
  end

  # AWAIT channel.attach() then AWAIT channel.presence.enterClient(client_id, data) for each member.
  def enter_members(realtime, channel_name, members)
    channel = on_reactor { realtime.channels.get(channel_name) }
    await_realtime("attach #{channel_name}") { channel.attach }
    members.each do |client_id, data|
      await_realtime("enterClient #{client_id}") { channel.presence.enter_client(client_id, data) }
    end
  end

  with_protocol_variants do
    # UTS: rest/integration/RSC24/batch-presence-multiple-channels-0
    it 'RSC24, BGR2 - batchPresence returns members across multiple channels', deviation: batch_presence_unimplemented do
      channel_a_name = "batch-presence-a-#{random_id}"
      channel_b_name = "batch-presence-b-#{random_id}"

      realtime = connected_realtime
      begin
        enter_members(realtime, channel_a_name, 'user-1' => 'data-a1', 'user-2' => 'data-a2')
        enter_members(realtime, channel_b_name, 'user-3' => 'data-b1')

        # Query via REST while realtime stays open, so presence persists.
        rest = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
        result = rest.batch_presence([channel_a_name, channel_b_name])

        expect(result.success_count).to eq(2)
        expect(result.failure_count).to eq(0)
        expect(result.results.length).to eq(2)

        result_a = result.results.find { |r| r.channel == channel_a_name }
        result_b = result.results.find { |r| r.channel == channel_b_name }

        expect(result_a).to be_a(Ably::Models::BatchPresenceSuccessResult)
        expect(result_a.presence.length).to eq(2)
        client_ids_a = result_a.presence.map(&:client_id)
        expect(client_ids_a).to include('user-1')
        expect(client_ids_a).to include('user-2')

        member_1 = result_a.presence.find { |m| m.client_id == 'user-1' }
        expect(member_1.data).to eq('data-a1')

        expect(result_b).to be_a(Ably::Models::BatchPresenceSuccessResult)
        expect(result_b.presence.length).to eq(1)
        expect(result_b.presence[0].client_id).to eq('user-3')
        expect(result_b.presence[0].data).to eq('data-b1')
      ensure
        await_realtime('close') { realtime.close }
      end
    end

    # UTS: rest/integration/RSC24/restricted-key-channel-failure-1
    it 'RSC24, BGF2 - Restricted key returns per-channel failure for unauthorized channels', deviation: batch_presence_unimplemented do
      allowed_channel = 'channel6'
      denied_channel = "denied-batch-#{random_id}"

      realtime = connected_realtime
      begin
        enter_members(realtime, allowed_channel, 'member-1' => 'hello')
        enter_members(realtime, denied_channel, 'member-2' => 'world')

        # keys[2] grants "channel6":["*"] and nothing on denied_channel.
        restricted_rest = sandbox_rest_client(sandbox.key(2).key_str, use_binary_protocol: use_binary_protocol)
        result = restricted_rest.batch_presence([allowed_channel, denied_channel])

        expect(result.success_count).to eq(1)
        expect(result.failure_count).to eq(1)
        expect(result.results.length).to eq(2)

        success = result.results.find { |r| r.channel == allowed_channel }
        failure = result.results.find { |r| r.channel == denied_channel }

        expect(success).to be_a(Ably::Models::BatchPresenceSuccessResult)
        expect(success.presence.length).to eq(1)
        expect(success.presence[0].client_id).to eq('member-1')

        expect(failure).to be_a(Ably::Models::BatchPresenceFailureResult)
        expect(failure.error).to be_a(Ably::Models::ErrorInfo)
        expect(failure.error.code).to eq(40160)
        expect(failure.error.status_code).to eq(401)
      ensure
        await_realtime('close') { realtime.close }
      end
    end

    # UTS: rest/integration/RSC24/empty-channel-presence-2
    it 'RSC24, BGR2b1, BGR2b2 - batchPresence with empty channel returns empty presence array', deviation: batch_presence_unimplemented do
      empty_channel = "batch-empty-#{random_id}"
      populated_channel = "batch-populated-#{random_id}"

      realtime = connected_realtime
      begin
        enter_members(realtime, populated_channel, 'someone' => 'here')

        rest = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
        result = rest.batch_presence([empty_channel, populated_channel])

        expect(result.success_count).to eq(2)
        expect(result.failure_count).to eq(0)
        expect(result.results.length).to eq(2)

        empty_result = result.results.find { |r| r.channel == empty_channel }
        populated_result = result.results.find { |r| r.channel == populated_channel }

        # The wire result has no presence key and no error, so it is a success result
        # (BGR2b2) whose presence is an empty array (BGR2b1), not nil.
        expect(empty_result).to be_a(Ably::Models::BatchPresenceSuccessResult)
        expect(empty_result.presence).to be_a(Array)
        expect(empty_result.presence.length).to eq(0)

        expect(populated_result).to be_a(Ably::Models::BatchPresenceSuccessResult)
        expect(populated_result.presence.length).to eq(1)
        expect(populated_result.presence[0].client_id).to eq('someone')
      ensure
        await_realtime('close') { realtime.close }
      end
    end
  end
end
