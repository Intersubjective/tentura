import 'package:test/test.dart';

import 'package:tentura_server/domain/util/agent_operation_digest.dart';

void main() {
  const controlFields = <String, Object>{
    'operation_id': 'contact-operation',
    'confirm': true,
    'requestState': 'opaque-round-trip-state',
    '_meta': {'test.example/trace': 'retried'},
  };
  for (final MapEntry(key: field, :value) in controlFields.entries) {
    test('the argument digest omits $field and detects business changes', () {
      const businessArgs = {'contact': 'Robin'};
      final digest = agentOperationArgumentHash(businessArgs);
      expect(
        agentOperationArgumentHash({'contact': 'Morgan'}),
        isNot(digest),
      );
      expect(
        agentOperationArgumentHash({...businessArgs, field: value}),
        digest,
      );
    });
  }
}
