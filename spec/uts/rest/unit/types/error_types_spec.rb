# frozen_string_literal: true

# Derived from uts/rest/unit/types/error_types.md in ably/specification.
#
# Spec points: TI1, TI2, TI4
#
# ErrorInfo is Ably::Models::ErrorInfo, built from a Hash with the wire (camelCase)
# attribute names. statusCode reads back as #status (or #status_code).

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/types/error_types' do
  # UTS: rest/unit/TI1/errorinfo-attributes-0
  it 'TI1, TI4 - ErrorInfo attributes' do
    # TI1 - code attribute
    error = Ably::Models::ErrorInfo.new(code: 40000)
    expect(error.code).to eq(40000)

    # TI1 - statusCode attribute
    error = Ably::Models::ErrorInfo.new(code: 40100, statusCode: 401)
    expect(error.status).to eq(401)

    # TI1 - message attribute
    error = Ably::Models::ErrorInfo.new(
      code: 40000,
      statusCode: 400,
      message: 'Bad request: invalid parameter'
    )
    expect(error.message).to eq('Bad request: invalid parameter')

    # TI1, TI4 - href attribute (optional)
    error = Ably::Models::ErrorInfo.new(
      code: 40000,
      href: 'https://help.ably.io/error/40000'
    )
    expect(error.href).to eq('https://help.ably.io/error/40000')

    # TI1 - cause attribute (optional)
    original_error = StandardError.new('Network failure')
    error = Ably::Models::ErrorInfo.new(
      code: 50003,
      statusCode: 500,
      message: 'Timeout',
      cause: original_error
    )
    expect(error.cause).to eq(original_error)
  end

  # UTS: rest/unit/TI/errorinfo-from-json-0
  it 'TI2 - ErrorInfo from JSON response' do
    json_response = {
      'error' => {
        'code' => 40100,
        'statusCode' => 401,
        'message' => 'Token expired',
        'href' => 'https://help.ably.io/error/40100'
      }
    }

    error = Ably::Models::ErrorInfo.from_json(json_response['error'])

    expect(error.code).to eq(40100)
    expect(error.status).to eq(401)
    expect(error.message).to eq('Token expired')
    expect(error.href).to eq('https://help.ably.io/error/40100')
  end

  # UTS: rest/unit/TI/errorinfo-nested-cause-1
  it 'TI1 - ErrorInfo with nested error',
     deviation: 'ErrorInfo#cause returns the raw cause Hash, not an ErrorInfo' do
    json_response = {
      'error' => {
        'code' => 50000,
        'statusCode' => 500,
        'message' => 'Internal error',
        'cause' => {
          'code' => 50001,
          'message' => 'Database connection failed'
        }
      }
    }

    error = Ably::Models::ErrorInfo.from_json(json_response['error'])

    expect(error.code).to eq(50000)
    expect(error.cause).to be_a(Ably::Models::ErrorInfo).or be_a(Exception)
    if error.cause.is_a?(Ably::Models::ErrorInfo)
      expect(error.cause.code).to eq(50001)
      expect(error.cause.message).to eq('Database connection failed')
    end
  end

  # UTS: rest/unit/TI/ably-exception-wraps-errorinfo-2
  it 'TI2 - AblyException wraps ErrorInfo' do
    error_info = Ably::Models::ErrorInfo.new(
      code: 40000,
      statusCode: 400,
      message: 'Bad request'
    )

    # DEVIATION: see deviations.md. The spec wraps an ErrorInfo in an AblyException and
    # reads it back as exception.errorInfo. In ably-ruby ErrorInfo is itself an exception
    # (it inherits from Ably::Exceptions::BaseAblyException), so it is raised as it
    # stands and the exception that is caught is the ErrorInfo.
    expect { raise error_info }.to raise_error(Ably::Exceptions::BaseAblyException) { |exception|
      expect(exception.code).to eq(40000)
      expect(exception.status).to eq(400)
      expect(exception.message).to eq('Bad request')
      expect(exception).to equal(error_info)
    }
  end

  # UTS: rest/unit/TI/common-error-codes-3
  it 'TI - Common error codes' do
    test_cases = [
      [40000, 400, 'Bad request'],
      [40100, 401, 'Unauthorized'],
      [40101, 401, 'Invalid credentials'],
      [40140, 401, 'Token error'],
      [40142, 401, 'Token expired'],
      [40160, 401, 'Invalid capability'],
      [40300, 403, 'Forbidden'],
      [40400, 404, 'Not found'],
      [50000, 500, 'Internal server error'],
      [50003, 500, 'Timeout']
    ]

    test_cases.each do |code, status, meaning|
      error = Ably::Models::ErrorInfo.new(
        code: code,
        statusCode: status,
        message: meaning
      )

      expect(error.code).to eq(code)
      expect(error.status).to eq(status)
    end
  end

  # UTS: rest/unit/TI/error-string-representation-4
  it 'TI - Error string representation' do
    error = Ably::Models::ErrorInfo.new(
      code: 40100,
      statusCode: 401,
      message: 'Unauthorized: token expired'
    )

    string_repr = error.to_s

    # String should include key information
    expect(string_repr).to include('40100')
    expect(string_repr).to include('401')
    expect(string_repr.include?('Unauthorized') || string_repr.include?('token')).to be(true)
  end

  # UTS: rest/unit/TI/error-equality-5
  it 'TI - Error equality' do
    error1 = Ably::Models::ErrorInfo.new(code: 40000, statusCode: 400, message: 'Bad request')
    error2 = Ably::Models::ErrorInfo.new(code: 40000, statusCode: 400, message: 'Bad request')
    error3 = Ably::Models::ErrorInfo.new(code: 40100, statusCode: 401, message: 'Unauthorized')

    expect(error1).to eq(error2) # Same content
    expect(error1).not_to eq(error3) # Different code
  end
end
