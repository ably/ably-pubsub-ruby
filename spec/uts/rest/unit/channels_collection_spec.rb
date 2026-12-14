# frozen_string_literal: true

# Derived from uts/rest/unit/channels_collection.md in ably/specification.
#
# Spec points: RSN1, RSN2, RSN3a, RSN4a, RSN4b

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/channels_collection' do
  # The specification needs no mock here, but every derived client is built on one; no
  # test in this file makes a request.
  def offline_client
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success }
    )
    rest_client(mock_http, key: 'appId.keyId:keySecret')
  end

  # The specification's channels.exists(name).
  #
  # DEVIATION: ably-ruby has no exists method. RSN2 asks only for some method to check
  # whether a channel exists, and Channels#fetch, which returns the channel or calls the
  # block when there is none, is the one ably-ruby documents for that purpose.
  def channel_exists?(client, name)
    !client.channels.fetch(name) { nil }.nil?
  end

  # UTS: rest/unit/RSN1/channels-collection-accessible-0
  it 'RSN1 - channels collection accessible via RestClient' do
    client = offline_client

    expect(client.channels).to be_a(Ably::PubSub::Http::Channels)
    expect(client.channels).not_to be_nil
  end

  # UTS: rest/unit/RSN2/check-channel-exists-0
  it 'RSN2 - check if channel exists' do
    channel_name = "test-RSN2-#{random_id}"

    client = offline_client

    # Before creating any channel
    exists_before = channel_exists?(client, channel_name)

    # Create the channel
    client.channels.get(channel_name)

    # After creating the channel
    exists_after = channel_exists?(client, channel_name)

    # Check for non-existent channel
    other_channel_name = "test-RSN2-other-#{random_id}"
    exists_other = channel_exists?(client, other_channel_name)

    expect(exists_before).to eq(false)
    expect(exists_after).to eq(true)
    expect(exists_other).to eq(false)
  end

  # UTS: rest/unit/RSN2/iterate-channels-1
  it 'RSN2 - iterate through existing channels' do
    channel_name_a = "test-RSN2-a-#{random_id}"
    channel_name_b = "test-RSN2-b-#{random_id}"
    channel_name_c = "test-RSN2-c-#{random_id}"

    client = offline_client

    # Create several channels
    client.channels.get(channel_name_a)
    client.channels.get(channel_name_b)
    client.channels.get(channel_name_c)

    # Iterate channels
    channel_names = client.channels.map(&:name)

    expect(channel_names).to include(channel_name_a)
    expect(channel_names).to include(channel_name_b)
    expect(channel_names).to include(channel_name_c)
    expect(channel_names.length).to eq(3)
  end

  # UTS: rest/unit/RSN3a/get-creates-new-channel-0
  it 'RSN3a - get creates new channel if none exists' do
    channel_name = "test-RSN3a-#{random_id}"

    client = offline_client

    channel = client.channels.get(channel_name)

    expect(channel).to be_a(Ably::PubSub::Http::Channel)
    expect(channel.name).to eq(channel_name)
    expect(channel_exists?(client, channel_name)).to eq(true)
  end

  # UTS: rest/unit/RSN3a/get-returns-existing-channel-1
  it 'RSN3a - get returns existing channel' do
    channel_name = "test-RSN3a-existing-#{random_id}"

    client = offline_client

    channel1 = client.channels.get(channel_name)
    channel2 = client.channels.get(channel_name)

    expect(channel1).to equal(channel2) # Same object reference
    expect(channel1.name).to eq(channel_name)
  end

  # UTS: rest/unit/RSN3a/subscript-creates-or-returns-2
  it 'RSN3a - operator subscript creates or returns channel' do
    channel_name = "test-RSN3a-subscript-#{random_id}"

    client = offline_client

    channel1 = client.channels[channel_name]
    channel2 = client.channels.get(channel_name)
    channel3 = client.channels[channel_name]

    expect(channel1).to equal(channel2)
    expect(channel2).to equal(channel3)
    expect(channel1.name).to eq(channel_name)
  end

  # UTS: rest/unit/RSN4a/release-removes-channel-0
  it 'RSN4a - release removes channel' do
    channel_name = "test-RSN4a-#{random_id}"

    client = offline_client

    client.channels.get(channel_name)
    expect(channel_exists?(client, channel_name)).to eq(true)

    client.channels.release(channel_name)

    expect(channel_exists?(client, channel_name)).to eq(false)
  end

  # UTS: rest/unit/RSN4b/release-nonexistent-noop-0
  it 'RSN4b - release on non-existent channel is no-op' do
    channel_name = "test-RSN4b-#{random_id}"

    client = offline_client

    # Release a channel that was never created — should not throw
    client.channels.release(channel_name)

    expect(channel_exists?(client, channel_name)).to eq(false)
  end

  # UTS: rest/unit/RSN3a/get-after-release-new-instance-3
  it 'RSN3a - get after release creates new channel' do
    channel_name = "test-RSN3a-release-#{random_id}"

    client = offline_client

    channel1 = client.channels.get(channel_name)

    client.channels.release(channel_name)

    channel2 = client.channels.get(channel_name)

    expect(channel1).not_to equal(channel2) # Different object instances
    expect(channel2.name).to eq(channel_name)
    expect(channel_exists?(client, channel_name)).to eq(true)
  end
end
