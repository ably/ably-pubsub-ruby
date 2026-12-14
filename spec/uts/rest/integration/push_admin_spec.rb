# frozen_string_literal: true

# Derived from uts/rest/integration/push_admin.md in ably/specification.
#
# Spec points: RSH1, RSH1a, RSH1b1, RSH1b2, RSH1b3, RSH1b4, RSH1b5, RSH1c1, RSH1c2,
# RSH1c3, RSH1c4, RSH1c5

require 'uts/uts_helper'

RSpec.describe 'UTS rest/integration/push_admin' do
  device_save_returns_response = 'RSH1b3: deviceRegistrations.save returns the raw HTTP response, not DeviceDetails'
  subscription_save_returns_response = 'RSH1c3: channelSubscriptions.save returns the raw HTTP response, not PushChannelSubscription'

  let(:client) { sandbox_rest_client(sandbox.key_str, use_binary_protocol: false) }
  let(:device_registrations) { client.push.admin.device_registrations }
  let(:channel_subscriptions) { client.push.admin.channel_subscriptions }

  def ios_device(id, device_token, client_id: nil)
    Ably::Models::DeviceDetails.new({
      id: id,
      client_id: client_id,
      platform: 'ios',
      form_factor: 'phone',
      push: Ably::Models::DevicePushDetails.new(
        recipient: { 'transportType' => 'apns', 'deviceToken' => device_token }
      )
    }.compact)
  end

  # UTS: rest/integration/RSH1a/push-publish-clientid-0
  it 'RSH1a - publish sends push notification to clientId' do
    client.push.admin.publish(
      { 'clientId' => 'test-client-push' },
      { 'notification' => { 'title' => 'Integration Test', 'body' => 'Hello from push admin' } }
    )
  end

  # UTS: rest/integration/RSH1a/push-publish-invalid-recipient-1
  it 'RSH1a - publish rejects invalid recipient' do
    # DEVIATION: see spec/uts/deviations.md. The specification expects an error with a
    # code; ably-ruby rejects the empty recipient before any request, as RSH1a asks,
    # with an ArgumentError, which carries no code.
    expect {
      client.push.admin.publish({}, { 'notification' => { 'title' => 'Test' } })
    }.to raise_error(ArgumentError, /Recipient data is empty/)
  end

  # UTS: rest/integration/RSH1b3/save-and-get-device-0
  it 'RSH1b3, RSH1b1 - save and get device registration', deviation: device_save_returns_response do
    device_id = "test-device-#{random_id}"

    begin
      saved = device_registrations.save(ios_device(device_id, "test-token-#{random_id}"))

      expect(saved).to be_a(Ably::Models::DeviceDetails)
      expect(saved.id).to eq(device_id)
      expect(saved.platform).to eq('ios')
      expect(saved.form_factor).to eq('phone')
      expect(saved.push.recipient['transportType']).to eq('apns')

      retrieved = device_registrations.get(device_id)
      expect(retrieved).to be_a(Ably::Models::DeviceDetails)
      expect(retrieved.id).to eq(device_id)
      expect(retrieved.platform).to eq('ios')
    ensure
      device_registrations.remove(device_id)
    end
  end

  # UTS: rest/integration/RSH1b3/update-device-registration-1
  it 'RSH1b3 - save updates existing device registration', deviation: device_save_returns_response do
    device_id = "test-device-update-#{random_id}"

    begin
      device_registrations.save(ios_device(device_id, 'token-v1'))
      updated = device_registrations.save(ios_device(device_id, 'token-v2'))

      expect(updated.id).to eq(device_id)
      expect(updated.push.recipient['deviceToken']).to eq('token-v2')

      retrieved = device_registrations.get(device_id)
      expect(retrieved.push.recipient['deviceToken']).to eq('token-v2')
    ensure
      device_registrations.remove(device_id)
    end
  end

  # UTS: rest/integration/RSH1b1/get-unknown-device-error-0
  it 'RSH1b1 - get returns error for unknown device' do
    expect { device_registrations.get("nonexistent-device-#{random_id}") }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.status).to eq(404)
    }
  end

  # UTS: rest/integration/RSH1b2/list-devices-filtered-0
  it 'RSH1b2 - list device registrations with filters' do
    device_id = "test-device-list-#{random_id}"
    device_registrations.save(Ably::Models::DeviceDetails.new(
      id: device_id,
      platform: 'android',
      form_factor: 'tablet',
      push: Ably::Models::DevicePushDetails.new(
        recipient: { 'transportType' => 'gcm', 'registrationToken' => 'test-token' }
      )
    ))

    begin
      result = device_registrations.list(device_id: device_id)

      expect(result).to be_a(Ably::Models::PaginatedResult)
      expect(result.items.length).to eq(1)
      expect(result.items[0].id).to eq(device_id)
      expect(result.items[0].platform).to eq('android')
    ensure
      device_registrations.remove(device_id)
    end
  end

  # UTS: rest/integration/RSH1b2/list-devices-pagination-1
  it 'RSH1b2 - list supports pagination with limit' do
    client_id = "test-client-list-#{random_id}"
    device_ids = []

    begin
      [1, 2, 3].each do |i|
        device_id = "test-device-limit-#{i}-#{random_id}"
        device_ids << device_id
        device_registrations.save(ios_device(device_id, "token-#{i}", client_id: client_id))
      end

      result = device_registrations.list(client_id: client_id, limit: '2')

      expect(result.items.length).to be <= 2
      expect(result.has_next?).to be true
    ensure
      device_ids.each { |device_id| device_registrations.remove(device_id) }
    end
  end

  # UTS: rest/integration/RSH1b4/remove-device-0
  it 'RSH1b4 - remove deletes device registration' do
    device_id = "test-device-remove-#{random_id}"
    device_registrations.save(ios_device(device_id, 'test-token'))

    device_registrations.remove(device_id)

    expect { device_registrations.get(device_id) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.status).to eq(404)
    }
  end

  # UTS: rest/integration/RSH1b4/remove-nonexistent-device-1
  it 'RSH1b4 - remove succeeds for nonexistent device' do
    device_registrations.remove("nonexistent-device-#{random_id}")
  end

  # UTS: rest/integration/RSH1b5/remove-where-clientid-0
  it 'RSH1b5 - removeWhere deletes devices by clientId' do
    client_id = "test-client-removeWhere-#{random_id}"
    device_ids = []
    [1, 2].each do |i|
      device_id = "test-device-rw-#{i}-#{random_id}"
      device_ids << device_id
      device_registrations.save(ios_device(device_id, "token-#{i}", client_id: client_id))
    end

    device_registrations.remove_where(client_id: client_id)

    result = device_registrations.list(client_id: client_id)
    expect(result.items.length).to eq(0)
  end

  # UTS: rest/integration/RSH1c3/save-and-list-subscriptions-0
  it 'RSH1c3, RSH1c1 - save and list channel subscriptions', deviation: subscription_save_returns_response do
    device_id = "test-device-sub-#{random_id}"
    channel_name = "pushenabled:test-sub-#{random_id}"
    device_registrations.save(ios_device(device_id, 'test-token'))

    begin
      saved = channel_subscriptions.save(Ably::Models::PushChannelSubscription.new(channel: channel_name, device_id: device_id))

      expect(saved).to be_a(Ably::Models::PushChannelSubscription)
      expect(saved.channel).to eq(channel_name)
      expect(saved.device_id).to eq(device_id)

      result = channel_subscriptions.list(channel: channel_name)
      expect(result).to be_a(Ably::Models::PaginatedResult)
      expect(result.items.length).to be >= 1
      found = false
      result.items.each do |sub|
        next unless sub.device_id == device_id

        found = true
        expect(sub.channel).to eq(channel_name)
      end
      expect(found).to be true
    ensure
      channel_subscriptions.remove(Ably::Models::PushChannelSubscription.new(channel: channel_name, device_id: device_id))
      device_registrations.remove(device_id)
    end
  end

  # UTS: rest/integration/RSH1c3/save-subscription-clientid-1
  it 'RSH1c3 - save channel subscription with clientId', deviation: subscription_save_returns_response do
    client_id = "test-client-sub-#{random_id}"
    channel_name = "pushenabled:test-clientsub-#{random_id}"

    begin
      saved = channel_subscriptions.save(Ably::Models::PushChannelSubscription.new(channel: channel_name, client_id: client_id))

      expect(saved.channel).to eq(channel_name)
      expect(saved.client_id).to eq(client_id)
    ensure
      channel_subscriptions.remove(Ably::Models::PushChannelSubscription.new(channel: channel_name, client_id: client_id))
    end
  end

  # UTS: rest/integration/RSH1c2/list-channels-with-subscriptions-0
  it 'RSH1c2 - listChannels returns channel names with subscriptions' do
    client_id = "test-client-lc-#{random_id}"
    channel_name = "pushenabled:test-listchannels-#{random_id}"
    channel_subscriptions.save(Ably::Models::PushChannelSubscription.new(channel: channel_name, client_id: client_id))

    begin
      result = channel_subscriptions.list_channels({})

      expect(result).to be_a(Ably::Models::PaginatedResult)
      expect(result.items).to include(channel_name)
    ensure
      channel_subscriptions.remove(Ably::Models::PushChannelSubscription.new(channel: channel_name, client_id: client_id))
    end
  end

  # UTS: rest/integration/RSH1c4/remove-channel-subscription-0
  it 'RSH1c4 - remove deletes channel subscription' do
    client_id = "test-client-rm-#{random_id}"
    channel_name = "pushenabled:test-remove-#{random_id}"
    channel_subscriptions.save(Ably::Models::PushChannelSubscription.new(channel: channel_name, client_id: client_id))

    channel_subscriptions.remove(Ably::Models::PushChannelSubscription.new(channel: channel_name, client_id: client_id))

    result = channel_subscriptions.list(channel: channel_name, client_id: client_id)
    expect(result.items.length).to eq(0)
  end

  # UTS: rest/integration/RSH1c4/remove-nonexistent-subscription-1
  it 'RSH1c4 - remove succeeds for nonexistent subscription' do
    channel_subscriptions.remove(Ably::Models::PushChannelSubscription.new(
      channel: "pushenabled:nonexistent-#{random_id}",
      client_id: 'nonexistent-client'
    ))
  end

  # UTS: rest/integration/RSH1c5/remove-where-subscriptions-0
  it 'RSH1c5 - removeWhere deletes subscriptions by clientId' do
    client_id = "test-client-rwsub-#{random_id}"
    channel_names = []
    [1, 2].each do |i|
      ch = "pushenabled:test-rwsub-#{i}-#{random_id}"
      channel_names << ch
      channel_subscriptions.save(Ably::Models::PushChannelSubscription.new(channel: ch, client_id: client_id))
    end

    channel_subscriptions.remove_where(client_id: client_id)

    result = channel_subscriptions.list(client_id: client_id)
    expect(result.items.length).to eq(0)
  end
end
