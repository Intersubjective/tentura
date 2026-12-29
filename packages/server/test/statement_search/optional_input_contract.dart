import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

const plans = '../../docs/plans';
const matrixPath = '$plans/statement-search/compatibility.json';

typedef Row = Map<String, Object?>;

List<Row> rows(String path) {
  final json = jsonDecode(File(path).readAsStringSync()) as Row;
  return (json['rows']! as List).cast<Row>();
}

String key(Row row) => '${row['operation']}.${row['input']}';

// The historical schema snapshot gets refreshed on reviewed edits. Keep the
// original property names and types here so a coordinated removal cannot pass.
const legacyTools = {
  'tentura_invite_seed_prompt_answer':
      'operation_id:string confirm:boolean subject_id:string slugs:array',
  'tentura_offer_help':
      'operation_id:string confirm:boolean request_id:string message:string',
  'tentura_people_add': 'operation_id:string dry_run:boolean rows:array',
  'tentura_person_update':
      'operation_id:string person_id:string note:string photo:object name:string emoji:string emails:array capabilities:array contact_name:string',
  'tentura_post_create_request':
      'operation_id:string title:string description:string needs:array primary_need:enum start_at:string end_at:string fact_ids:array post_id:string invitees:array close_post:boolean confirm:boolean',
  'tentura_request_create_child':
      'operation_id:string title:string description:string needs:array primary_need:enum start_at:string end_at:string fact_ids:array parent_request_id:string source_message_id:string',
  'tentura_request_draft':
      'operation_id:string request_id:string title:string description:string needs:array primary_need:enum start_at:string end_at:string deadline_date:string',
  'tentura_request_edit':
      'operation_id:string request_id:string title:string description:string needs:array primary_need:enum start_at:string end_at:string deadline_date:string confirm:boolean context:string tags:array lat:number long:number address_label:string is_discoverable:boolean',
  'tentura_request_share':
      'request_id:string recipients:array notes:string preapprove:boolean operation_id:string confirm:boolean',
  'tentura_request_update':
      'operation_id:string confirm:boolean request_id:string title:string description:string status:enum',
  'tentura_seed_routing_attestation':
      'operation_id:string confirm:boolean person_id:string slugs:array',
  'tentura_share_update':
      'request_id:string recipient_id:string note:string reasons:array operation_id:string confirm:boolean',
};

const capabilityNames = {
  'needs',
  'primary_need',
  'primaryNeedSlug',
  'capabilities',
  'helpTypes',
  'reasons',
  'recipientReasons',
  'slugs',
};

// Used against both the reviewed offline snapshot and live tools/list. A
// nested row's required list is independent of its envelope's required list.
const retiredSeedTools = {
  'tentura_invite_seed_prompt_answer',
  'tentura_seed_routing_attestation',
};
Map<String, bool> toolFlags(Map<String, Row> tools, {bool historical = false}) {
  final flags = <String, bool>{};
  for (final entry in legacyTools.entries) {
    final name = entry.key;
    if (!historical && retiredSeedTools.contains(name)) {
      expect(tools, isNot(contains(name)));
      continue;
    }
    final schema = tools[name]!['inputSchema']! as Row;
    final properties = schema['properties']! as Row;
    for (final pair in entry.value.split(' ')) {
      final parts = pair.split(':');
      if (!historical && capabilityNames.contains(parts.first)) {
        expect(properties, isNot(contains(parts.first)), reason: name);
        continue;
      }
      final property = properties[parts.first]! as Row;
      if (parts.last == 'enum') {
        expect(property['enum'], isNotEmpty, reason: '$name.${parts.first}');
      } else {
        expect(property['type'], parts.last, reason: '$name.${parts.first}');
      }
    }
    void inspect(Row object, String prefix) {
      final required = object['required'] as List? ?? const [];
      for (final input in (object['properties']! as Row).keys.where(
        capabilityNames.contains,
      )) {
        flags['$name.$prefix$input'] = required.contains(input);
      }
    }

    inspect(schema, '');
    if (name == 'tentura_people_add') {
      final item = (properties['rows']! as Row)['items']! as Row;
      final fields = item['properties']! as Row;
      expect(
        fields.keys,
        containsAll([
          'name',
          'client_key',
          'emails',
          'emoji',
          'note',
          'tagIds',
          if (historical) 'capabilities',
        ]),
      );
      inspect(item, 'rows.');
    }
  }
  if (!historical) expect(flags, isEmpty);
  return flags;
}
