# frozen_string_literal: true

# Derived from uts/rest/integration/pagination.md in ably/specification.
#
# Spec points: TG1, TG2, TG3, TG4, TG5

require 'uts/uts_helper'

RSpec.describe 'UTS rest/integration/pagination' do
  # Publishes event-1..event-count and polls until history holds all of them.
  def publish_and_await_history(channel, count, timeout:)
    (1..count).each { |i| channel.publish("event-#{i}", i.to_s) }

    poll_until("#{count} messages in history", interval: 0.5, timeout: timeout) do
      channel.history.items.length == count
    end
  end

  # UTS: rest/integration/TG1/items-and-navigation-0
  it 'TG1, TG2 - PaginatedResult items and navigation' do
    client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: false)
    channel = client.channels.get("pagination-basic-#{random_id}")
    publish_and_await_history(channel, 15, timeout: 15)

    page1 = channel.history(limit: 5)

    expect(page1.items).to be_a(Array)
    expect(page1.items.length).to eq(5)

    expect(page1.has_next?).to be true
    expect(page1.last?).to be false
  end

  # UTS: rest/integration/TG3/next-retrieves-page-0
  it 'TG3 - next() retrieves subsequent page' do
    client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: false)
    channel = client.channels.get("pagination-next-#{random_id}")
    publish_and_await_history(channel, 12, timeout: 15)

    page1 = channel.history(limit: 5)
    page2 = page1.next
    page3 = page2.next

    expect(page1.items.length).to eq(5)
    expect(page2.items.length).to eq(5)
    expect(page3.items.length).to eq(2)

    all_ids = []
    [page1, page2, page3].each do |page|
      page.items.each do |item|
        expect(all_ids).not_to include(item.id)
        all_ids << item.id
      end
    end

    expect(all_ids.length).to eq(12)
  end

  # UTS: rest/integration/TG4/first-retrieves-page-0
  it 'TG4 - first() retrieves first page' do
    client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: false)
    channel = client.channels.get("pagination-first-#{random_id}")
    publish_and_await_history(channel, 10, timeout: 15)

    page1 = channel.history(limit: 3)
    page2 = page1.next
    first_page = page2.first

    expect(first_page.items.length).to eq(page1.items.length)

    first_page.items.each_index do |i|
      expect(first_page.items[i].id).to eq(page1.items[i].id)
    end
  end

  # UTS: rest/integration/TG5/iterate-all-pages-0
  it 'TG5 - Iterate through all pages' do
    client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: false)
    channel = client.channels.get("pagination-iterate-#{random_id}")
    message_count = 25
    publish_and_await_history(channel, message_count, timeout: 30)

    all_messages = []
    page = channel.history(limit: 7)

    loop do
      all_messages.concat(page.items)
      break unless page.has_next?

      page = page.next
    end

    expect(all_messages.length).to eq(message_count)

    event_names = all_messages.map(&:name)
    (1..message_count).each do |i|
      expect(event_names).to include("event-#{i}")
    end
  end

  # UTS: rest/integration/TG3/next-last-page-null-1
  it 'TG - next() on last page returns null' do
    client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: false)
    channel = client.channels.get("pagination-lastnext-#{random_id}")
    publish_and_await_history(channel, 3, timeout: 10)

    page = channel.history(limit: 10)

    expect(page.items.length).to eq(3)
    expect(page.has_next?).to be false
    expect(page.last?).to be true

    next_page = page.next
    expect(next_page.nil? || next_page.items.length == 0).to be true
  end
end
