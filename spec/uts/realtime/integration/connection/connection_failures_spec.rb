# frozen_string_literal: true

# Derived from uts/realtime/integration/connection/connection_failures_test.md in ably/specification.
#
# Spec points: RTN14a, RTN14g

require 'uts/uts_helper'
require 'base64'
require 'faraday'

# No app is provisioned for the whole file: RTN14a connects with credentials for an
# application that does not exist, and RTN14g provisions and deletes its own app.
RSpec.describe 'UTS realtime/integration/connection/connection_failures' do
  # UTS: realtime/integration/RTN14a/invalid-key-failed-0
  it 'RTN14a - Invalid API key causes FAILED' do
    client = sandbox_realtime_client('invalid.key:secret', auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :failed, timeout: 15)

    expect(client.connection.state).to eq(:failed)
    expect(client.connection.error_reason).not_to be_nil
    expect([40005, 40101]).to include(client.connection.error_reason.code)
    expect([401, 404]).to include(client.connection.error_reason.status_code)

    close_client(client)
  end

  # UTS: realtime/integration/RTN14g/revoked-key-failed-0
  it 'RTN14g - Key of a deleted app causes FAILED' do
    # An app of its own, from ably-common's test-app-setup.json, as the shared sandbox app is
    doomed = UTS::Sandbox.new
    doomed.create
    doomed_key = doomed.key(0).key_str

    response = Faraday.delete("#{UTS::Sandbox.base_url}/apps/#{doomed.app_id}", nil,
                              'Authorization' => "Basic #{Base64.strict_encode64(doomed_key)}")
    expect(response.status).to eq(204)

    client = sandbox_realtime_client(doomed_key, auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :failed, timeout: 15)

    expect(client.connection.state).to eq(:failed)
    expect(client.connection.error_reason).not_to be_nil
    error_reason = client.connection.error_reason
    expect([[40300, 403], [40400, 404]]).to include([error_reason.code, error_reason.status_code])

    close_client(client)
  end
end
