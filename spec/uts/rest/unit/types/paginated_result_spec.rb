# frozen_string_literal: true

# Derived from uts/rest/unit/types/paginated_result.md in ably/specification.
#
# Spec points: TG1, TG2, TG3, TG4
#
# hasNext() and isLast() are PaginatedResult#has_next? and #last?.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/types/paginated_result' do
  next_link_deviation = 'PaginatedResult#next and #first fail on a Link URL not starting with ./'

  # UTS: rest/unit/TG1/paginated-result-items-0
  it 'TG1 - PaginatedResult items attribute' do
    # UTS SPEC ERROR: the specification labels items TG1, hasNext/isLast TG2, next TG3 and
    # first TG4. features.md has items as TG3, next TG4, first TG5, hasNext TG6 and isLast
    # TG7. See deviations.md.
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          { 'id' => 'item1', 'name' => 'e1', 'data' => 'd1' },
          { 'id' => 'item2', 'name' => 'e2', 'data' => 'd2' }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    result = channel.history

    expect(result.items).to be_a(Array)
    expect(result.items.length).to eq(2)
    expect(result.items[0].id).to eq('item1')
    expect(result.items[1].id).to eq('item2')
  end

  # UTS: rest/unit/TG2/has-next-is-last-0
  it 'TG2 - hasNext() and isLast() methods' do
    # Test Case 1: Has more pages
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [{ 'id' => 'item1' }], {
          'Link' => '</channels/test/messages?cursor=next123>; rel="next"'
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    result = channel.history

    expect(result.has_next?).to eq(true)
    expect(result.last?).to eq(false)

    # Test Case 2: No more pages
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [{ 'id' => 'item1' }], {}) # No Link header for next
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    result = channel.history

    expect(result.has_next?).to eq(false)
    expect(result.last?).to eq(true)
  end

  # UTS: rest/unit/TG3/next-fetches-next-page-0
  it 'TG3 - next() method', deviation: next_link_deviation do
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1

        if request_count == 1
          # First page
          req.respond_with(200, [{ 'id' => 'page1-item1' }, { 'id' => 'page1-item2' }], {
            'Link' => '</channels/test/messages?cursor=abc123>; rel="next"'
          })
        else
          # Second page
          req.respond_with(200, [{ 'id' => 'page2-item1' }], {}) # Last page
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    page1 = channel.history
    page2 = page1.next

    # First page
    expect(page1.items.length).to eq(2)
    expect(page1.items[0].id).to eq('page1-item1')
    expect(page1.has_next?).to eq(true)

    # Second page
    expect(page2.items.length).to eq(1)
    expect(page2.items[0].id).to eq('page2-item1')
    expect(page2.has_next?).to eq(false)

    # Verify next request used cursor from Link header
    next_request = captured_requests[1]
    expect(next_request.url.query_params).to include('cursor')
    expect(next_request.url.query_params['cursor']).to eq('abc123')
  end

  # UTS: rest/unit/TG4/first-returns-first-page-0
  it 'TG4 - first() method', deviation: next_link_deviation do
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1

        if request_count == 1
          # Initial request
          req.respond_with(200, [{ 'id' => 'item1' }], {
            'Link' => '</channels/test/messages?cursor=next>; rel="next", </channels/test/messages>; rel="first"'
          })
        elsif request_count == 2
          # Next page
          req.respond_with(200, [{ 'id' => 'item2' }], {
            'Link' => '</channels/test/messages>; rel="first"'
          })
        else
          # First page again
          req.respond_with(200, [{ 'id' => 'item1' }], {
            'Link' => '</channels/test/messages?cursor=next>; rel="next"'
          })
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    page1 = channel.history
    page2 = page1.next
    first_page = page2.first

    expect(first_page.items[0].id).to eq('item1')
  end

  # UTS: rest/unit/TG/empty-result-handling-0
  it 'TG - Empty result' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [], {})
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    result = channel.history

    expect(result.items).to be_a(Array)
    expect(result.items.length).to eq(0)
    expect(result.has_next?).to eq(false)
    expect(result.last?).to eq(true)
  end

  # UTS: rest/unit/TG/link-header-parsing-1
  it 'TG - Link header parsing' do
    test_cases = [
      ['</path?cursor=abc>; rel="next"', true],
      ['</path?cursor=abc>; rel="next", </path>; rel="first"', true],
      ['</path>; rel="first"', false],
      ['', false]
    ]

    test_cases.each do |link_header, expected_has_next|
      captured_requests = []

      mock_http = UTS::MockHttpClient.new(
        on_connection_attempt: ->(conn) { conn.respond_with_success },
        on_request: lambda do |req|
          captured_requests << req

          if link_header.empty?
            req.respond_with(200, [{ 'id' => 'item' }], {})
          else
            req.respond_with(200, [{ 'id' => 'item' }], { 'Link' => link_header })
          end
        end
      )
      client = rest_client(mock_http, key: 'appId.keyId:keySecret')
      result = client.channels.get('test').history

      expect(result.has_next?).to eq(expected_has_next)
    end
  end

  # UTS: rest/unit/TG/type-parameter-items-2
  it 'TG - PaginatedResult type parameter' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [
          { 'id' => 'msg1', 'name' => 'event', 'data' => 'test' }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    # History returns PaginatedResult<Message>
    history_result = channel.history
    expect(history_result.items[0]).to be_a(Ably::Models::Message)
  end

  # UTS: rest/unit/TG/next-on-last-page-3
  it 'TG - next() on last page' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [{ 'id' => 'item' }], {}) # No next link
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    result = channel.history
    expect(result.last?).to eq(true)

    next_result = result.next

    # Implementation may either:
    # 1. Return null
    # 2. Return empty PaginatedResult
    # 3. Throw an exception
    expect(next_result.nil? || next_result.items.length.zero?).to be(true)
  end

  # UTS: rest/unit/TG/pagination-preserves-auth-4
  it 'TG - Pagination preserves authentication', deviation: next_link_deviation do
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1

        if request_count == 1
          req.respond_with(200, [{ 'id' => 'item1' }], {
            'Link' => '</channels/test/messages?cursor=next>; rel="next"'
          })
        else
          req.respond_with(200, [{ 'id' => 'item2' }])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    page1 = channel.history
    page1.next

    # Both requests should have Authorization header
    expect(captured_requests[0].headers).to include('Authorization')
    expect(captured_requests[1].headers).to include('Authorization')
    expect(captured_requests[0].headers['Authorization']).to eq(captured_requests[1].headers['Authorization'])
  end

  # UTS: rest/unit/TG/pagination-relative-urls-5
  it 'TG - Pagination with relative URLs', deviation: next_link_deviation do
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1

        if request_count == 1
          req.respond_with(200, [{ 'id' => 'item1' }], {
            'Link' => '</channels/test/messages?page=2>; rel="next"'
          })
        else
          req.respond_with(200, [{ 'id' => 'item2' }])
        end
      end
    )
    # NOTE: ably-ruby has no restHost option (TO3k2); endpoint given as a hostname (REC1b2)
    # names the same host. See deviations.md.
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', endpoint: 'rest.ably.io')
    channel = client.channels.get('test')

    page1 = channel.history
    page1.next

    # Second request should use full URL
    expect(captured_requests[1].url.host).to eq('rest.ably.io')
    expect(captured_requests[1].url.path).to eq('/channels/test/messages')
    expect(captured_requests[1].url.query_params).to include('page')
  end

  # UTS: rest/unit/TG/multiple-link-relations-6
  it 'TG - Multiple Link relations' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [{ 'id' => 'item1' }], {
          'Link' => '</channels/test/messages?page=2>; rel="next", ' \
                    '</channels/test/messages?page=1>; rel="first", ' \
                    '</channels/test/messages?page=5>; rel="last"'
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    result = channel.history

    expect(result.has_next?).to eq(true)
    # Implementation should be able to navigate to next, first, or last pages
  end

  # UTS: rest/unit/TG/pagination-presence-results-7
  it 'TG - Pagination with presence results', deviation: next_link_deviation do
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1

        if request_count == 1
          req.respond_with(200, [{ 'action' => 1, 'clientId' => 'client1' }], {
            'Link' => '</channels/test/presence?page=2>; rel="next"'
          })
        else
          req.respond_with(200, [{ 'action' => 1, 'clientId' => 'client2' }])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    page1 = channel.presence.get
    page2 = page1.next

    expect(page1).to be_a(Ably::Models::PaginatedResult)
    expect(page1.items).to all(be_a(Ably::Models::PresenceMessage))
    expect(page1.items[0].client_id).to eq('client1')
    expect(page2.items[0].client_id).to eq('client2')
  end

  # UTS: rest/unit/TG/pagination-includes-headers-8
  it 'TG - Pagination includes request headers', deviation: next_link_deviation do
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1

        if request_count == 1
          req.respond_with(200, [{ 'id' => 'item1' }], {
            'Link' => '</channels/test/messages?cursor=next>; rel="next"'
          })
        else
          req.respond_with(200, [{ 'id' => 'item2' }])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    page1 = channel.history
    page1.next

    # Check headers on pagination request
    next_request = captured_requests[1]
    expect(next_request.headers).to include('X-Ably-Version')
    expect(next_request.headers).to include('Ably-Agent')
    expect(next_request.headers['Ably-Agent']).to include('ably-')
  end

  # UTS: rest/unit/TG/error-handling-on-next-9
  it 'TG - Error handling on next()', deviation: next_link_deviation do
    captured_requests = []
    request_count = 0

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1

        if request_count == 1
          req.respond_with(200, [{ 'id' => 'item1' }], {
            'Link' => '</channels/test/messages?cursor=invalid>; rel="next"'
          })
        else
          req.respond_with(404, {
            'error' => {
              'code' => 40400,
              'statusCode' => 404,
              'message' => 'Not found'
            }
          })
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get('test')

    page1 = channel.history

    expect { page1.next }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.status).to eq(404)
      expect(error.code).to eq(40400)
    }
  end
end
