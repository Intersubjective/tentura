import 'package:test/test.dart';

/// Bind the production derivation function here once the helper has a caller.
typedef DeriveDownstreamKey =
    String Function(
      String grant,
      String tool,
      String operationId,
      int effectIndex,
      int targetLimit,
    );

void registerDownstreamKeyTest(DeriveDownstreamKey derive) {
  test(
    'downstream keys separate grants, tools and effects within the target limit',
    () {
      const grant = '00000000-0000-4000-8000-000000000001';
      const otherGrant = '00000000-0000-4000-8000-000000000002';
      const tool = 'message_send';
      String key({
        String grantId = grant,
        String toolName = tool,
        int effectIndex = 0,
        int maxLength = 64,
      }) => derive(grantId, toolName, 'op-123', effectIndex, maxLength);

      final expected = key();
      final keys = {
        expected,
        key(grantId: otherGrant),
        key(toolName: 'message_reply'),
        key(effectIndex: 1),
      };
      expect(keys, hasLength(4));
      for (final value in keys) {
        expect(
          value,
          matches(RegExp(r'^ag1_[A-Z2-7]{1,60}$', caseSensitive: false)),
        );
        expect(value.length, lessThanOrEqualTo(64));
      }
      expect(expected, startsWith('ag1_'));
      expect(
        expected.substring(4).toUpperCase(),
        'ISJ5HEOWT6FT3WKNPST4PJPZJMGSH4DOGSRZT66WW7SSSHFS7SCQ',
      );
      expect(key(), expected);
      expect(key(maxLength: 24), expected.substring(0, 24));
    },
  );
}
