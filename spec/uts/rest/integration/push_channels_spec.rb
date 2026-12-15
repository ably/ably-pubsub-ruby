# frozen_string_literal: true

# Derived from uts/rest/integration/push_channels.md in ably/specification.
#
# Spec points: RSH6a, RSH7a, RSH7b, RSH7c, RSH7d

require 'uts/uts_helper'

RSpec.describe 'UTS rest/integration/push_channels' do
  # The specification: "If the sandbox or platform does not support push device
  # registration, these tests should be skipped." ably-ruby is a server-side library: its
  # client has no LocalDevice (RSH8), and every PushChannel method raises
  # PushNotificationsNotSupported.
  def skip_unless_local_device_supported(client)
    client.device
  rescue Ably::Exceptions::PushNotificationsNotSupported
    skip 'The platform does not support push device registration, so the specification says to skip (see spec/uts/deviations.md)'
  end

  # UTS: rest/integration/RSH7a/subscribe-unsubscribe-device-0
  it 'RSH7a, RSH7c - subscribeDevice and unsubscribeDevice round-trip' do
    # Registers the device and verifies subscriptions server-side (needs push-admin)
    admin = sandbox_rest_client(sandbox.key_str, use_binary_protocol: false)
    # Performs the PushChannel operations under test, as the device. keys[1] can
    # push-subscribe only the device it authenticates as (RSH6a).
    client = sandbox_rest_client(sandbox.key(1).key_str, use_binary_protocol: false)
    skip_unless_local_device_supported(client)

    device_id = "test-device-pushchan-#{random_id}"
    channel_name = "pushenabled:test-rsh7a-#{random_id}"
    device_token = "test-apns-token-#{random_id}"

    # Register the device with the request push.admin.device_registrations.save sends
    # (RSH1b3), through request() because the server issues the deviceIdentityToken in
    # the response body.
    # DEVIATION: request() has no version parameter (RSC19f), so the version goes in a header.
    registration = admin.request(
      :put,
      "/push/deviceRegistrations/#{encode_uri_component(device_id)}",
      {},
      {
        'id' => device_id,
        'platform' => 'ios',
        'formFactor' => 'phone',
        'push' => { 'recipient' => { 'transportType' => 'apns', 'deviceToken' => device_token } }
      },
      { 'X-Ably-Version' => '3' }
    )
    expect(registration.status_code).to eq(200)

    # The X-Ably-DeviceToken header (RSH6a) takes the token string inside the
    # deviceIdentityToken object.
    device_identity_token = registration.items[0]['deviceIdentityToken']['token']

    begin
      client.device = Ably::Models::LocalDevice.new(
        id: device_id,
        device_identity_token: device_identity_token,
        client_id: nil
      )
      channel = client.channels.get(channel_name)

      channel.push.subscribe_device

      result = admin.push.admin.channel_subscriptions.list(channel: channel_name, device_id: device_id)
      expect(result.items.length).to be >= 1
      found = result.items.any? { |sub| sub.device_id == device_id && sub.channel == channel_name }
      expect(found).to be true

      channel.push.unsubscribe_device

      result_after = admin.push.admin.channel_subscriptions.list(channel: channel_name, device_id: device_id)
      expect(result_after.items.length).to eq(0)
    ensure
      admin.push.admin.device_registrations.remove(device_id)
    end
  end

  # UTS: rest/integration/RSH7b/subscribe-unsubscribe-client-0
  it 'RSH7b, RSH7d - subscribeClient and unsubscribeClient round-trip' do
    client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: false)
    skip_unless_local_device_supported(client)

    client_id = "test-client-pushchan-#{random_id}"
    channel_name = "pushenabled:test-rsh7b-#{random_id}"

    client.device = Ably::Models::LocalDevice.new(
      id: "test-device-#{random_id}",
      device_identity_token: 'test-device-identity-token',
      client_id: client_id
    )
    channel = client.channels.get(channel_name)

    channel.push.subscribe_client_id

    result = client.push.admin.channel_subscriptions.list(channel: channel_name, client_id: client_id)
    expect(result.items.length).to be >= 1
    found = result.items.any? { |sub| sub.client_id == client_id && sub.channel == channel_name }
    expect(found).to be true

    channel.push.unsubscribe_client_id

    result_after = client.push.admin.channel_subscriptions.list(channel: channel_name, client_id: client_id)
    expect(result_after.items.length).to eq(0)
  end
end
