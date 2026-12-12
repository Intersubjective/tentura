import 'package:test/test.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/policy/beacon_creation_policy.dart';

void main() {
  // Leave one slot at the public policy's boundary: acceptance with one
  // cluster and refusal with two observe the count without testing internals.
  final prefix = 'x' * 2047;
  String normalize(String body) =>
      BeaconCreationPolicy.normalizeStandaloneDescription(
        body,
        kind: BeaconKind.post,
        draft: true,
      );

  for (final (label, cluster) in [
    ('combining mark', 'e\u0301'),
    ('regional-indicator flag', '🇺🇦'),
    ('ZWJ family', '👨‍👩‍👧'),
  ]) {
    test('a $label occupies exactly one text slot', () {
      expect(normalize('$prefix$cluster'), '$prefix$cluster');
      expect(
        () => normalize('$prefix$cluster$cluster'),
        throwsA(
          isA<BeaconCreateException>().having(
            (e) => e.code.codeNumber,
            'code',
            const BeaconExceptionCodes(
              BeaconExceptionCode.beaconCreateException,
            ).codeNumber,
          ),
        ),
      );
    });
  }

  test('surrounding whitespace takes no slots beside a ZWJ family', () {
    expect(normalize('  👨‍👩‍👧  '), '👨‍👩‍👧');
    expect(normalize('  $prefix👨‍👩‍👧  '), '$prefix👨‍👩‍👧');
  });
}
