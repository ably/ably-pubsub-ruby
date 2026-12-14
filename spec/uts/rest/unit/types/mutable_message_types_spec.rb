# frozen_string_literal: true

# Derived from uts/rest/unit/types/mutable_message_types.md in ably/specification.
#
# Spec points: TM2j, TM2r, TM2s, TM2s1, TM2s2, TM2s3, TM2s4, TM2s5, TM2u, TM5, TM8, TM8a,
# MOP2a, MOP2b, MOP2c, UDR1, UDR2, UDR2a, TAN1, TAN2, TAN2a-TAN2l
#
# MessageAction is Ably::Models::Message::ACTION: toInt() is #to_i and fromInt(n) is
# ACTION[n]. toJson is #as_json, the wire-ready Hash, and fromJson is .from_json. The types
# the specification names but ably-ruby lacks are given the names they would have:
# Ably::Models::MessageVersion, Ably::Models::MessageAnnotations and
# Ably::Models::Annotation.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/types/mutable_message_types' do
  let(:message_action) { Ably::Models::Message::ACTION }

  # UTS: rest/unit/TM5/message-action-enum-values-0
  it 'TM5 - MessageAction enum values' do
    expect(message_action.MessageCreate.to_i).to eq(0)
    expect(message_action.MessageUpdate.to_i).to eq(1)
    expect(message_action.MessageDelete.to_i).to eq(2)
    expect(message_action.Meta.to_i).to eq(3)
    expect(message_action.MessageSummary.to_i).to eq(4)
    expect(message_action.MessageAppend.to_i).to eq(5)

    # Round-trip from int
    expect(message_action[0]).to eq(message_action.MessageCreate)
    expect(message_action[5]).to eq(message_action.MessageAppend)
  end

  # UTS: rest/unit/TM2j/action-and-serial-fields-0
  it 'TM2j, TM2r - Message has action and serial fields' do
    msg = Ably::Models::Message.new(
      name: 'test',
      data: 'hello',
      serial: 'serial-1',
      action: message_action.MessageUpdate
    )

    expect(msg.serial).to eq('serial-1')
    expect(msg.action).to eq(message_action.MessageUpdate)

    json_data = msg.as_json
    expect(json_data['serial']).to eq('serial-1')
    expect(json_data['action']).to eq(1) # Numeric wire value for MESSAGE_UPDATE
    expect(json_data['name']).to eq('test')
    expect(json_data['data']).to eq('hello')
  end

  # UTS: rest/unit/TM2s/version-populated-from-wire-0
  it 'TM2s - Message.version populated from wire',
     deviation: 'Message#version is the raw Hash, not a MessageVersion' do
    msg = Ably::Models::Message.from_json(
      'serial' => 'msg-serial-1',
      'name' => 'test',
      'data' => 'hello',
      'version' => {
        'serial' => 'version-serial-1',
        'timestamp' => 1700000001000,
        'clientId' => 'editor-1',
        'description' => 'fixed typo',
        'metadata' => { 'reason' => 'typo', 'tool' => 'editor' }
      }
    )

    expect(msg.version).not_to be_nil
    expect(msg.version).to be_a(Ably::Models::MessageVersion)
    expect(msg.version.serial).to eq('version-serial-1')
    expect(as_ms(msg.version.timestamp)).to eq(1700000001000)
    expect(msg.version.client_id).to eq('editor-1')
    expect(msg.version.description).to eq('fixed typo')
    expect(msg.version.metadata['reason']).to eq('typo')
    expect(msg.version.metadata['tool']).to eq('editor')
  end

  # UTS: rest/unit/TM2s1/version-defaults-from-message-0
  it 'TM2s1, TM2s2 - Message.version defaults when not on wire',
     deviation: 'Message#version is nil when absent from the wire (TM2s)' do
    msg = Ably::Models::Message.from_json(
      'serial' => 'msg-serial-1',
      'timestamp' => 1700000000000,
      'name' => 'test',
      'data' => 'hello'
    )

    # version must be initialized even though not on wire
    expect(msg.version).not_to be_nil
    expect(msg.version).to be_a(Ably::Models::MessageVersion)

    # TM2s1: version.serial defaults to message serial
    expect(msg.version.serial).to eq('msg-serial-1')

    # TM2s2: version.timestamp defaults to message timestamp
    expect(as_ms(msg.version.timestamp)).to eq(1700000000000)

    # Other fields should be null
    expect(msg.version.client_id).to be_nil
    expect(msg.version.description).to be_nil
    expect(msg.version.metadata).to be_nil
  end

  # UTS: rest/unit/TM2u/annotations-defaults-empty-0
  it 'TM2u, TM8a - Message.annotations defaults to empty',
     deviation: 'Message has no annotations attribute (TM2u)' do
    msg = Ably::Models::Message.from_json(
      'serial' => 'msg-serial-1',
      'name' => 'test'
    )

    expect(msg.annotations).not_to be_nil
    expect(msg.annotations).to be_a(Ably::Models::MessageAnnotations)
    expect(msg.annotations.summary).not_to be_nil
    expect(msg.annotations.summary).to be_empty # No keys
  end

  # UTS: rest/unit/MOP2a/message-operation-fields-0
  it 'MOP2a-c - MessageOperation fields' do
    op = Ably::Models::MessageOperation.new(
      clientId: 'user-1',
      description: 'edit description',
      metadata: { 'reason' => 'typo', 'tool' => 'editor' }
    )

    expect(op.client_id).to eq('user-1')
    expect(op.description).to eq('edit description')
    expect(op.metadata['reason']).to eq('typo')
    expect(op.metadata['tool']).to eq('editor')

    # Serialization
    json_data = op.as_json
    expect(json_data['clientId']).to eq('user-1')
    expect(json_data['description']).to eq('edit description')
    expect(json_data['metadata']['reason']).to eq('typo')

    # All-null construction
    empty_op = Ably::Models::MessageOperation.new
    expect(empty_op.client_id).to be_nil
    expect(empty_op.description).to be_nil
    expect(empty_op.metadata).to be_nil

    empty_json = empty_op.as_json
    expect(empty_json).not_to include('clientId')
    expect(empty_json).not_to include('description')
    expect(empty_json).not_to include('metadata')
  end

  # UTS: rest/unit/UDR2a/update-delete-result-fields-0
  it 'UDR2a - UpdateDeleteResult fields' do
    # Non-null versionSerial
    result1 = Ably::Models::UpdateDeleteResult.from_json('versionSerial' => 'version-serial-abc')
    expect(result1).to be_a(Ably::Models::UpdateDeleteResult)
    expect(result1.version_serial).to eq('version-serial-abc')

    # Null versionSerial (message superseded)
    result2 = Ably::Models::UpdateDeleteResult.from_json('versionSerial' => nil)
    expect(result2.version_serial).to be_nil

    # Missing versionSerial key treated as null
    result3 = Ably::Models::UpdateDeleteResult.from_json({})
    expect(result3.version_serial).to be_nil
  end

  # UTS: rest/unit/TAN2/annotation-attributes-and-action-0
  it 'TAN2 - Annotation type attributes and action encoding',
     deviation: 'no Annotation type (TAN1)' do
    ann = Ably::Models::Annotation.from_json(
      'id' => 'ann-id-1',
      'action' => 0,
      'clientId' => 'user-1',
      'name' => 'like',
      'count' => 5,
      'data' => 'thumbs-up',
      'encoding' => nil,
      'timestamp' => 1700000000000,
      'serial' => 'ann-serial-1',
      'messageSerial' => 'msg-serial-1',
      'type' => 'com.example.reaction',
      'extras' => { 'custom' => 'metadata' }
    )

    annotation_action = Ably::Models::Annotation::ACTION

    expect(ann).to be_a(Ably::Models::Annotation)
    expect(ann.id).to eq('ann-id-1')
    expect(ann.action).to eq(annotation_action.AnnotationCreate)
    expect(ann.client_id).to eq('user-1')
    expect(ann.name).to eq('like')
    expect(ann.count).to eq(5)
    expect(ann.data).to eq('thumbs-up')
    expect(as_ms(ann.timestamp)).to eq(1700000000000)
    expect(ann.serial).to eq('ann-serial-1')
    expect(ann.message_serial).to eq('msg-serial-1')
    expect(ann.type).to eq('com.example.reaction')
    expect(ann.extras['custom']).to eq('metadata')

    # AnnotationAction numeric values
    expect(annotation_action.AnnotationCreate.to_i).to eq(0)
    expect(annotation_action.AnnotationDelete.to_i).to eq(1)
    expect(annotation_action[0]).to eq(annotation_action.AnnotationCreate)
    expect(annotation_action[1]).to eq(annotation_action.AnnotationDelete)
  end
end
