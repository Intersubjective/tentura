@Tags(['repo-files'])
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

const _shared = 'package:tentura_root/domain/constellation/';
const _entry = '${_shared}constellation_rearrange_all.dart';

void main() {
  test(
    'rearranging an own tag places everyone deterministically and keeps pins in drag bounds',
    () async {
      final entry = await Isolate.resolvePackageUri(Uri.parse(_entry));
      expect(entry, isNotNull, reason: 'Server must resolve $_entry');
      final library = File.fromUri(entry!);
      expect(library.existsSync(), isTrue, reason: 'Missing shared $_entry');

      // Only the clamp's location is variable: it can move with the drag
      // cluster or be extracted into a smaller shared library. Give the
      // statically imported server fixture just that one helper.
      final directory = library.parent;
      final clampDeclaration = RegExp(
        r'\bconstellationClampToDragBounds\s*\(\s*ConstellationPoint\b',
      );
      final clamp = directory
          .listSync(recursive: true)
          .whereType<File>()
          .singleWhere(
            (file) =>
                file.path.endsWith('.dart') &&
                clampDeclaration.hasMatch(file.readAsStringSync()),
          );
      final clampPath = clamp.path.substring(directory.path.length + 1);
      final fixture = File(
        'test/support/constellation_rearrange_all_fixture.dart',
      ).absolute.uri;
      final probe =
          '''
import 'dart:isolate';
import '$_shared$clampPath' show constellationClampToDragBounds;
import '$fixture';
void main(List<String> args, SendPort reply) {
  runRearrangementFixture(reply, constellationClampToDragBounds);
}
''';
      final replies = ReceivePort();
      addTearDown(replies.close);
      await Isolate.spawnUri(
        Uri.dataFromString(probe),
        const [],
        replies.sendPort,
        packageConfig: await Isolate.packageConfig,
        onError: replies.sendPort,
        onExit: replies.sendPort,
      );
      final reply = await replies.first;
      expect(reply, isA<Map<String, Object?>>());
      final result = reply as Map<String, Object?>;
      final positions = result['positions']! as Map<String, List<double>>;
      expect(positions.keys, containsAll(['ego', 'pat', 'ana', 'bo', 'cy']));
      expect(result['pinned'], contains('pat'));
      expect(result['outOfBounds'], isEmpty);
      expect(result['tags'], contains('friends'));
      expect(result['again'], equals(positions));
    },
  );
}
