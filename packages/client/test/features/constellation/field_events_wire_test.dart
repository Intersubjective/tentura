import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/features/constellation/data/repository/constellation_targeted_read_repository.dart';

import '../../support/remote_wire_harness.dart';

const _image = {
  '__typename': 'v2_image',
  'id': 'c183d0c0-e02b-4333-a123-d1a000000001',
  'author_id': 'Ufieldauthor1',
  'hash': 'greenhouse',
  'width': 120,
  'height': 90,
  'created_at': '2026-03-01T10:00:00Z',
};

const _events = [
  {
    '__typename': 'v2_ConstellationFieldEvent',
    'key': 'server:closed:42',
    'type': 'closure',
    'beaconId': 'Bfeclosed001',
    'title': 'Собрать теплицу',
    'authorId': 'Ufieldauthor1',
    'authorName': 'Анна',
    'authorImage': _image,
    'occurredAt': '2026-12-29T11:10:09.123456Z',
  },
  {
    '__typename': 'v2_ConstellationFieldEvent',
    'key': 'server:help:41',
    'type': 'enoughHelp',
    'beaconId': 'Bfeenough001',
    'title': 'Ремонт',
    'authorId': 'Ufieldother01',
    'authorName': 'Мария 1',
    'authorImage': null,
    'occurredAt': '2026-12-29T13:05:01.002+03:00',
  },
  {
    '__typename': 'v2_ConstellationFieldEvent',
    'key': 'server:help:40',
    'type': 'enoughHelp',
    'beaconId': 'Bfeclosed001',
    'title': 'Собрать теплицу',
    'authorId': 'Ufieldauthor1',
    'authorName': 'Анна',
    'authorImage': _image,
    'occurredAt': '2026-12-27T18:00:00Z',
  },
];

// Keep the absent read observable without a dynamic method call. Dart resolves
// a real instance method before this extension, inferring the production page
// and event types directly. This fallback never supplies any data.
extension AbsentFieldEventsRead on ConstellationTargetedReadRepository {
  // The signature only lets the analyzer check the assertions before the
  // instance method exists. No value is constructed or cast to this shape.
  Future<
    ({
      bool capped,
      List<
        ({
          String key,
          Object type,
          String beaconId,
          String title,
          String authorId,
          String authorName,
          ImageEntity? authorImage,
          DateTime occurredAt,
        })
      >
      events,
    })
  >
  Function()?
  get fetchFieldEvents => null;
}

Object _typeName(Object value) => value is Enum ? value.name : value;

Future<T> _invoke<T>(Future<T> Function()? read) {
  expect(
    read,
    isNotNull,
    reason: 'The targeted Field repository has no transition read',
  );
  return read!();
}

final class _SelectedFields extends RecursiveVisitor {
  final names = <String>{};

  @override
  void visitFieldNode(FieldNode node) {
    names.add(node.name.value);
    super.visitFieldNode(node);
  }
}

Future<void> _checkRead(
  List<Map<String, Object?>> rows, {
  required bool capped,
}) async {
  final sent = <WireSent>[];
  final paths = <String>[];
  final fields = _SelectedFields();
  final headers = <Map<String, String>>[];
  await withRemoteWire(
    {
      'ConstellationFieldEventsFetch': {
        '__typename': 'query_root',
        'constellationFieldEvents': {
          '__typename': 'v2_ConstellationFieldEvents',
          'events': rows,
          'capped': capped,
        },
      },
    },
    sent,
    (remote) async {
      final repository = ConstellationTargetedReadRepository(remote);
      final page = await _invoke(repository.fetchFieldEvents);
      expect(sent.single.operationName, 'ConstellationFieldEventsFetch');
      expect(
        fields.names,
        containsAll([
          'constellationFieldEvents',
          'events',
          'capped',
          'key',
          'type',
          'beaconId',
          'title',
          'authorId',
          'authorName',
          'authorImage',
          'occurredAt',
          'id',
          'hash',
          'width',
          'height',
          'author_id',
        ]),
      );
      expect(paths.single, endsWith('/api/v2/graphql'));
      expect(
        headers.single.entries
            .singleWhere((h) => h.key.toLowerCase() == 'authorization')
            .value,
        'Bearer test-token',
      );
      expect(page.capped, capped);
      final events = page.events;
      expect(events, hasLength(rows.length));
      for (final (index, row) in rows.indexed) {
        final event = events[index];
        expect(event.key, row['key']);
        expect(_typeName(event.type), row['type']);
        expect(event.beaconId, row['beaconId']);
        expect(event.title, row['title']);
        expect(event.authorId, row['authorId']);
        expect(event.authorName, row['authorName']);
        final at = event.occurredAt;
        expect(at.isUtc, isTrue);
        expect(at, DateTime.parse(row['occurredAt']! as String).toUtc());
        final image = event.authorImage;
        if (row['authorImage'] == null) {
          expect(image, isNull);
        } else {
          expect(image, isNotNull);
          expect(image!.id, _image['id']);
          expect(image.authorId, _image['author_id']);
          expect(image.width, _image['width']);
          expect(image.height, _image['height']);
          expect(image.blurHash, _image['hash']);
        }
      }
    },
    onOperation: (_, document) => parseString(document).accept(fields),
    requestPaths: paths,
    requestHeaders: headers,
  ).timeout(const Duration(seconds: 10));
}

void main() {
  for (final capped in [true, false]) {
    test(
      'Field event entities keep both types, server order, keys, UTC times, titles and authors with capped = $capped',
      () => _checkRead(_events, capped: capped),
    );
  }
  test(
    'an empty Field event response maps to an empty uncapped list',
    () => _checkRead(const [], capped: false),
  );
}
