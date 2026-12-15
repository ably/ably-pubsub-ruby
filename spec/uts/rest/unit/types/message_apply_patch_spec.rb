# frozen_string_literal: true

# Derived from uts/rest/unit/types/message_apply_patch.md in ably/specification.
#
# Spec points: TM9, TM9a, TM9b, TM9c, TM9d, TM9d1-TM9d4, TM9e, TM9f, TM9f1-TM9f5, TM9g,
# TM9g1-TM9g4
#
# ably-ruby implements neither MESSAGE_PATCH nor Message.applyPatch. The tests are written
# against the API the specification describes, under the names ably-ruby would give it:
# Message.apply_patch(message, patch), Message#patches and Message::ACTION.MessagePatch.
# fromEncoded is Message.from_encoded and toJson is #as_json. An ErrorInfo's statusCode is
# #status. In Ruby binary data and text are both Strings, told apart by their encoding: a
# String the specification calls Binary is ASCII-8BIT, and one it calls String is UTF-8.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/types/message_apply_patch' do
  let(:message_action) { Ably::Models::Message::ACTION }

  # The specification's decode(values): a message as the SDK decodes it on receipt.
  def decode(values = {})
    Ably::Models::Message.from_encoded({ 'serial' => 's1', 'timestamp' => 1 }.merge(values))
  end

  # The specification's decode_patch(patches, values): a MESSAGE_PATCH carrying +patches+.
  def decode_patch(patches, values = {})
    decode({
      'action' => 6, # MESSAGE_PATCH
      'version' => { 'serial' => 'v2', 'timestamp' => 2 },
      'patches' => patches
    }.merge(values))
  end

  # The specification's Message.applyPatch(message, patch).
  def apply_patch(message, patch)
    Ably::Models::Message.apply_patch(message, patch)
  end

  # Message.applyPatch(message, patch) FAILS WITH error, with the given code and statusCode 400.
  def expect_patch_rejected(message, patch, code)
    expect { apply_patch(message, patch) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(code)
      expect(error.status).to eq(400)
    }
  end

  # ASSERT value IS String: text, as distinct from binary.
  def expect_text(value)
    expect(value).to be_a(String)
    expect(value.encoding).to eq(Encoding::UTF_8)
  end

  # ASSERT value IS Binary.
  def expect_binary(value)
    expect(value).to be_a(String)
    expect(value.encoding).to eq(Encoding::BINARY)
  end

  # ASSERT encoding IS null OR encoding == ""
  def expect_no_encoding(encoding)
    expect(encoding.nil? || encoding == '').to be(true), "expected no encoding, got #{encoding.inspect}"
  end

  # UTS: rest/unit/TM9f3/apply-to-decoded-data-0
  it 'TM9d, TM9f3, TM9g1 - applies operations to decoded JSON data',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode(
      'name' => 'reply',
      'data' => '{"content":[{"type":"text","text":"Hel"}],"meta":{"kept":true}}',
      'encoding' => 'json',
      'extras' => { 'headers' => { 'status' => 'streaming', 'model' => 'm1' } }
    )
    patch = decode_patch(
      'data' => [
        { 'op' => 'append', 'path' => '/content/0/text', 'data' => 'lo' },
        { 'op' => 'set', 'path' => '/content/-', 'data' => '{"type":"tool"}', 'encoding' => 'json' },
        { 'op' => 'set', 'path' => '/done', 'data' => 'true', 'encoding' => 'json' }
      ],
      'extras' => {
        'headers' => [
          { 'op' => 'set', 'key' => 'status', 'value' => 'complete' },
          { 'op' => 'remove', 'key' => 'model' }
        ]
      }
    )

    patched = apply_patch(message, patch)

    expect(patched.action).to eq(message_action.MessageUpdate)
    expect(patched.serial).to eq('s1')
    expect(patched.name).to eq('reply')
    expect(patched.version.serial).to eq('v2')
    expect(patched.data).to eq(
      'content' => [{ 'type' => 'text', 'text' => 'Hello' }, { 'type' => 'tool' }],
      'meta' => { 'kept' => true },
      'done' => true
    )
    expect_no_encoding(patched.encoding)
    expect(patched.extras).to eq('headers' => { 'status' => 'complete' })
    expect(patched.patches).to be_nil
    expect(patched).to be_a(Ably::Models::Message)
  end

  # UTS: rest/unit/TM9d/keeps-message-fields-0
  it 'TM9d - keeps the message\'s fields other than data, extras and version',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode('clientId' => 'author', 'connectionId' => 'c1', 'data' => 'Hel')
    patch = decode_patch(
      { 'data' => [{ 'op' => 'append', 'data' => 'lo' }] },
      { 'clientId' => 'patcher', 'connectionId' => 'c2', 'timestamp' => 2 }
    )

    patched = apply_patch(message, patch)

    expect(patched.client_id).to eq('author')
    expect(patched.connection_id).to eq('c1')
    expect(as_ms(patched.timestamp)).to eq(1)
    expect(patched.version.serial).to eq('v2')
    expect(patched.data).to eq('Hello')
  end

  # UTS: rest/unit/TM9c/message-not-mutated-0
  it 'TM9c - does not mutate the message',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode(
      'action' => 0, # MESSAGE_CREATE
      'data' => '{"a":{"text":"x"},"b":{"unchanged":true},"list":[1]}',
      'encoding' => 'json',
      'extras' => { 'headers' => { 'h' => 'v' } }
    )
    before = message.as_json
    patch = decode_patch(
      'data' => [
        { 'op' => 'append', 'path' => '/a/text', 'data' => 'y' },
        { 'op' => 'set', 'path' => '/list/-', 'data' => '2', 'encoding' => 'json' }
      ],
      'extras' => { 'headers' => [{ 'op' => 'set', 'key' => 'h', 'value' => 'w' }] }
    )

    patched = apply_patch(message, patch)

    expect(message.as_json).to eq(before)
    expect(message.action).to eq(message_action.MessageCreate)
    expect(message.data).to eq('a' => { 'text' => 'x' }, 'b' => { 'unchanged' => true }, 'list' => [1])
    expect(message.extras).to eq('headers' => { 'h' => 'v' })

    expect(patched.data).to eq('a' => { 'text' => 'xy' }, 'b' => { 'unchanged' => true }, 'list' => [1, 2])
    expect(patched.extras).to eq('headers' => { 'h' => 'w' })
  end

  # UTS: rest/unit/TM9f5/apply-to-json-text-0
  it 'TM9f5 - applies operations to JSON text',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    text = '{ "content" : [ {"text":"Hel"} ], "n": 1.0 }'
    message = decode('data' => text)
    patch = decode_patch(
      'data' => [
        { 'op' => 'append', 'path' => '/content/0/text', 'data' => 'lo "world"' },
        { 'op' => 'set', 'path' => '/obj', 'data' => '{ "spaced" : 1 }', 'encoding' => 'json' },
        { 'op' => 'set', 'path' => '/content/-', 'data' => 'end' }
      ]
    )

    patched = apply_patch(message, patch)

    expect_text(patched.data)
    expect(JSON.parse(patched.data)).to eq(
      'content' => [{ 'text' => 'Hello "world"' }, 'end'],
      'n' => 1,
      'obj' => { 'spaced' => 1 }
    )
    expect_no_encoding(patched.encoding)
  end

  # UTS: rest/unit/TM9f3/path-on-binary-rejected-0
  it 'TM9f3 - a path operation on binary data cannot be applied',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    text = '{ "content" : [ {"text":"Hel"} ] }'
    message = decode('data' => Base64.strict_encode64(text), 'encoding' => 'base64')
    patch = decode_patch(
      'data' => [{ 'op' => 'append', 'path' => '/content/0/text', 'data' => 'lo' }]
    )

    expect_patch_rejected(message, patch, 40013)
  end

  # UTS: rest/unit/TM9f5/remove-from-json-text-0
  it 'TM9f5, TM9f3g - removes members and elements from JSON text',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    patch = decode_patch(
      'data' => [
        { 'op' => 'remove', 'path' => '/a/1' },
        { 'op' => 'remove', 'path' => '/b' },
        { 'op' => 'remove', 'path' => '/c' },
        { 'op' => 'remove', 'path' => '/d/only' }
      ]
    )
    message = Ably::Models::Message.new(serial: 's1', data: '{"a":[1,2,3],"b":2,"c":3,"d":{"only":true}}')

    patched = apply_patch(message, patch)

    expect_text(patched.data)
    expect(JSON.parse(patched.data)).to eq('a' => [1, 3], 'd' => {})

    # Last of several
    message2 = Ably::Models::Message.new(serial: 's1', data: '{"a":1, "b":2}')
    patch2 = decode_patch('data' => [{ 'op' => 'remove', 'path' => '/b' }])

    patched2 = apply_patch(message2, patch2)

    expect_text(patched2.data)
    expect(JSON.parse(patched2.data)).to eq('a' => 1)
  end

  # UTS: rest/unit/TM9f5/escaped-member-name-0
  it 'TM9f5, TM9f3a - escaped member names are matched by their value',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode('data' => '{"a\\u0062":"x","c/d":"y"}')
    patch = decode_patch(
      'data' => [
        { 'op' => 'append', 'path' => '/ab', 'data' => '1' },
        { 'op' => 'append', 'path' => '/c~1d', 'data' => '2' }
      ]
    )

    patched = apply_patch(message, patch)

    expect_text(patched.data)
    expect(JSON.parse(patched.data)).to eq('ab' => 'x1', 'c/d' => 'y2')
  end

  # UTS: rest/unit/TM9f5/json-string-escaping-0
  it 'TM9f5, TM9f5d - strings written into JSON text are escaped',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode('data' => '{"t":""}')
    patch = decode_patch(
      'data' => [
        { 'op' => 'append', 'path' => '/t', 'data' => "q\"b\\n\nt\tc\u0001\u001f/é<>&" },
        { 'op' => 'set', 'path' => "/new\nkey", 'data' => 'v' }
      ]
    )

    patched = apply_patch(message, patch)

    expect_text(patched.data)
    expect(JSON.parse(patched.data)).to eq('t' => "q\"b\\n\nt\tc\u0001\u001f/é<>&", "new\nkey" => 'v')
  end

  # UTS: rest/unit/TM9f2/apply-to-whole-data-0
  it 'TM9f2 - applies operations to the whole of data',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    append = decode_patch('data' => [{ 'op' => 'append', 'data' => ' world' }])

    # TM9f2c — string
    expect(apply_patch(decode('data' => 'hello'), append).data).to eq('hello world')

    # TM9f2b — absent data
    appended = apply_patch(decode({}), append)
    expect(appended.data).to eq(' world')
    expect_no_encoding(appended.encoding)

    append_binary = decode_patch('data' => [{ 'op' => 'append', 'data' => 'Aw==', 'encoding' => 'base64' }])

    # TM9f2c — binary
    appended = apply_patch(decode('data' => 'AQI=', 'encoding' => 'base64'), append_binary)
    expect_binary(appended.data)
    expect(appended.data).to eq(Base64.decode64('AQID'))
    expect_no_encoding(appended.encoding)

    # TM9f2b — absent data, binary
    appended = apply_patch(decode({}), append_binary)
    expect(appended.data).to eq(Base64.decode64('Aw=='))
    expect_no_encoding(appended.encoding)

    # TM9f2a — set to a JSON value
    set = decode_patch('data' => [{ 'op' => 'set', 'data' => '{"a":1}', 'encoding' => 'json' }])
    patched = apply_patch(decode('data' => 'hello'), set)
    expect(patched.data).to eq('a' => 1)
    expect_no_encoding(patched.encoding)

    # TM9f2a — set to a string
    set_string = decode_patch('data' => [{ 'op' => 'set', 'data' => 'replaced' }])
    expect(apply_patch(decode('data' => '{"a":1}', 'encoding' => 'json'), set_string).data).to eq('replaced')

    # TM9f2a — set to a JSON scalar
    [['null', nil], ['1', 1], ['true', true], ['"s"', 's']].each do |text, value|
      set_scalar = decode_patch('data' => [{ 'op' => 'set', 'data' => text, 'encoding' => 'json' }])
      patched = apply_patch(decode('data' => 'hello'), set_scalar)
      expect(patched.data).to eq(value)
      expect_no_encoding(patched.encoding)
    end

    # TM9f2a — set to binary
    set_binary = decode_patch('data' => [{ 'op' => 'set', 'data' => 'AQI=', 'encoding' => 'base64' }])
    patched = apply_patch(decode('data' => 'hello'), set_binary)
    expect(patched.data).to eq(Base64.decode64('AQI='))
    expect_no_encoding(patched.encoding)

    # TM9f2a — set with another encoding, which is kept
    set_encoded = decode_patch(
      'data' => [{ 'op' => 'set', 'data' => 'AQI=', 'encoding' => 'cipher+aes-128-cbc/base64' }]
    )
    patched = apply_patch(decode('data' => 'hello'), set_encoded)
    expect(patched.data).to eq(Base64.decode64('AQI='))
    expect(patched.encoding).to eq('cipher+aes-128-cbc')
  end

  # UTS: rest/unit/TM9f2d/append-whole-non-string-0
  it 'TM9f2d - rejects whole-data operations that cannot be applied',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode('data' => '{"a":1}', 'encoding' => 'json')

    append = decode_patch('data' => [{ 'op' => 'append', 'data' => 'x' }])
    expect_patch_rejected(message, append, 40013)

    remove = decode_patch('data' => [{ 'op' => 'remove' }])
    expect_patch_rejected(message, remove, 40013)

    # A string cannot be appended to binary data, nor binary to a string
    binary = decode('data' => 'AQI=', 'encoding' => 'base64')
    expect_patch_rejected(binary, append, 40013)

    append_binary = decode_patch('data' => [{ 'op' => 'append', 'data' => 'AQI=', 'encoding' => 'base64' }])
    expect_patch_rejected(decode('data' => 'text'), append_binary, 40013)

    # TM9f2b, TM9f2c — the operation's encoding must be empty
    append_json = decode_patch('data' => [{ 'op' => 'append', 'data' => '"x"', 'encoding' => 'json' }])
    [decode({}), decode('data' => 'text')].each do |target|
      expect_patch_rejected(target, append_json, 40013)
    end
  end

  # UTS: rest/unit/TM9e/atomic-rejection-0
  it 'TM9e - rejects the whole patch if any operation is rejected',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode('data' => '{"a":"x"}', 'encoding' => 'json', 'extras' => { 'headers' => { 'h' => 'v' } })
    patch = decode_patch(
      'data' => [
        { 'op' => 'append', 'path' => '/a', 'data' => 'y' },
        { 'op' => 'append', 'path' => '/missing', 'data' => 'y' }
      ],
      'extras' => { 'headers' => [{ 'op' => 'set', 'key' => 'h', 'value' => 'w' }] }
    )

    expect_patch_rejected(message, patch, 40013)

    expect(message.data).to eq('a' => 'x')
    expect(message.extras).to eq('headers' => { 'h' => 'v' })
  end

  # UTS: rest/unit/TM9f3/invalid-operations-rejected-0
  it 'TM9f1, TM9f3 - rejects operations that cannot be applied',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    cases = [
      # [data, operation]
      [{ 'a' => 1 }, { 'op' => 'append', 'path' => '/a', 'data' => 'x' }], # TM9f3f: not a string
      [{ 'a' => [] }, { 'op' => 'append', 'path' => '/a/-', 'data' => 'x' }], # TM9f3f: "-"
      [{ 'a' => 'x' }, { 'op' => 'append', 'path' => '/a', 'data' => '"y"', 'encoding' => 'json' }], # TM9f3f: encoding not empty
      [{ 'a' => [] }, { 'op' => 'remove', 'path' => '/a/-' }], # TM9f3g: "-"
      [{ 'a' => [] }, { 'op' => 'set', 'path' => '/a/0', 'data' => 'x' }], # TM9f3e: no element 0
      [{ 'a' => [1] }, { 'op' => 'set', 'path' => '/a/01', 'data' => 'x' }], # TM9f3e: leading zero is not an index
      [{ 'a' => 1 }, { 'op' => 'set', 'path' => '/a/b', 'data' => 'x' }], # TM9f3c: parent is a number
      [{ 'a' => 1 }, { 'op' => 'set', 'path' => '/x/y', 'data' => 'x' }], # TM9f3b: /x does not exist
      [{ 'a' => 1 }, { 'op' => 'set', 'path' => 'a', 'data' => 'x' }], # TM9f3a: no leading "/"
      [{ 'a' => 1 }, { 'op' => 'set', 'path' => '/~2', 'data' => 'x' }], # TM9f3a: invalid "~" escape
      [{ 'a' => 1 }, { 'op' => 'remove', 'path' => '/b' }], # TM9f3g: /b does not exist
      [{ 'a' => 1 }, { 'op' => 'move', 'path' => '/a' }], # TM9f1: unknown op
      [{ 'a' => 1 }, { 'op' => 'set', 'path' => '/a', 'data' => 'x', 'encoding' => 'utf-8' }], # TM9f1: encoding not json
      [{ 'a' => 1 }, { 'op' => 'set', 'path' => '/a', 'data' => 'AQI=', 'encoding' => 'base64' }] # TM9f3i: binary value
    ]

    cases.each do |data, op|
      [
        decode('data' => JSON.generate(data), 'encoding' => 'json'), # decoded JSON
        decode('data' => JSON.generate(data)) # JSON text
      ].each do |message|
        patch = decode_patch('data' => [op])
        expect_patch_rejected(message, patch, 40013)
      end
    end

    # TM9f3 — a path operation on data that is not a JSON object or array
    not_container = decode('data' => 'plain text')
    patch = decode_patch('data' => [{ 'op' => 'set', 'path' => '/a', 'data' => 'x' }])
    expect { apply_patch(not_container, patch) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40013)
    }

    # TM9f1 — an encoding other than json cannot be applied to an append to the whole of data either
    append_encoded = decode_patch('data' => [{ 'op' => 'append', 'data' => 'x', 'encoding' => 'utf-8' }])
    expect_patch_rejected(decode('data' => 'text'), append_encoded, 40013)
  end

  # UTS: rest/unit/TM9g1/remove-missing-header-0
  it 'TM9g1 - rejects removing a header that does not exist',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode('data' => 'x')
    patch = decode_patch('extras' => { 'headers' => [{ 'op' => 'remove', 'key' => 'h' }] })

    expect_patch_rejected(message, patch, 40013)
  end

  # UTS: rest/unit/TM9g1/set-header-adds-extras-1
  it 'TM9g1 - set header adds extras and headers when absent',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode('data' => 'x')
    patch = decode_patch('extras' => { 'headers' => [{ 'op' => 'set', 'key' => 'status', 'value' => 'done' }] })

    expect(apply_patch(message, patch).extras).to eq('headers' => { 'status' => 'done' })
  end

  # UTS: rest/unit/TM9g2/user-claim-operations-0
  it 'TM9d, TM9g2, TM9g4 - sets or removes the user claim, ignoring the patch\'s own extras',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode('data' => 'x', 'extras' => { 'headers' => { 'h' => 'v' }, 'userClaim' => 'moderator' })

    set = decode_patch(
      { 'data' => [{ 'op' => 'append', 'data' => 'y' }], 'extras' => { 'userClaim' => { 'op' => 'set', 'value' => 'guest' } } },
      { 'extras' => { 'push' => { 'notification' => { 'title' => 't' } }, 'userClaim' => 'guest' } }
    )
    patched = apply_patch(message, set)
    expect(patched.extras).to eq('headers' => { 'h' => 'v' }, 'userClaim' => 'guest')
    expect(patched.version.serial).to eq('v2')

    remove = decode_patch(
      'data' => [{ 'op' => 'append', 'data' => 'y' }],
      'extras' => { 'userClaim' => { 'op' => 'remove' } }
    )
    expect(apply_patch(message, remove).extras).to eq('headers' => { 'h' => 'v' })

    # Removing a missing claim succeeds, and leaves no extras (TM9g4)
    unclaimed = decode('data' => 'x')
    expect(apply_patch(unclaimed, remove).extras).to be_nil
  end

  # UTS: rest/unit/TM9g3/privileged-remove-0
  it 'TM9g3 - removes privileged extras',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode('data' => 'x', 'extras' => { 'headers' => { 'h' => 'v' }, 'privileged' => { 'skipRule' => '*' } })
    patch = decode_patch(
      'extras' => {
        'headers' => [{ 'op' => 'set', 'key' => 'h', 'value' => 'w' }],
        'privileged' => { 'op' => 'remove' }
      }
    )

    expect(apply_patch(message, patch).extras).to eq('headers' => { 'h' => 'w' })
  end

  # UTS: rest/unit/TM9a/reject-non-patch-or-serial-0
  it 'TM9a, TM9b - rejects a patch for another message, or a message that is not a patch',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode('data' => 'x')

    # TM9b
    other = decode_patch({ 'data' => [{ 'op' => 'append', 'data' => 'y' }] }, { 'serial' => 's2' })
    expect_patch_rejected(message, other, 40000)

    # TM9a
    expect_patch_rejected(message, message, 40000)
  end

  # UTS: rest/unit/TM9f4/reserved-member-name-0
  it 'TM9f4 - sets a member named like a language-reserved key as an ordinary member',
     deviation: 'MESSAGE_PATCH and Message.applyPatch are not implemented' do
    message = decode('data' => '{}', 'encoding' => 'json')
    patch = decode_patch(
      'data' => [{ 'op' => 'set', 'path' => '/__proto__', 'data' => '{"polluted":true}', 'encoding' => 'json' }]
    )

    patched = apply_patch(message, patch)

    expect(patched.data.keys).to eq(['__proto__'])
    expect(patched.data['__proto__']).to eq('polluted' => true)
  end
end
