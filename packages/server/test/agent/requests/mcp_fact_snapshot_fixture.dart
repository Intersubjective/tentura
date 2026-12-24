import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:test/test.dart';

import 'package:tentura_server/domain/port/image_repository_port.dart';

import 'mcp_child_fixture.dart';

/// Every stored revision of the Facts of one Request or Post, with the id of
/// the Fact each was copied from. A changed row is a changed history.
Future<List<JsonObject>> factSnapshots(Lifecycle f, String id) async => [
  for (final row in await f.api.oauth.query(
    '''
SELECT f.id, f.origin_fact_card_id AS origin, f.visibility, f.fact_text,
       f.revision_seq, r.seq, r.fact_text AS revision_text, r.attachments_json::text AS attachments
FROM public.beacon_fact_card f
LEFT JOIN public.beacon_fact_card_revision r ON r.fact_card_id = f.id
WHERE f.beacon_id = @id ORDER BY f.id, r.seq
''',
    {'id': id},
  ))
    row.toColumnMap(),
];

typedef PhotoFact = ({String id, int seq, JsonObject file, Uint8List bytes});

/// An active Discussion-only Fact with one image, at revision two.
Future<PhotoFact> pinPhotoFact(String place, String author, String text) async {
  final facts = getIt<BeaconFactCardCase>();
  final id = await pinFact(place, author, 'Draft of $text', room: true);
  final bytes = image.encodePng(image.Image(width: 9, height: 7));
  final file = await facts.uploadAttachment(
    actorUserId: author,
    beaconId: place,
    attachmentBytes: Stream.value(bytes),
    attachmentFilename: 'gate.png',
    attachmentMimeType: 'image/png',
  );
  final seq = await facts.correct(
    factCardId: id,
    beaconId: place,
    actorUserId: author,
    baseRevisionSeq: 1,
    newText: text,
    attachmentsJson: '[$file]',
  );
  return (id: id, seq: seq, file: jsonDecode(file) as JsonObject, bytes: bytes);
}

Future<void> unpinFact(String place, String author, String fact) async =>
    expect(
      await getIt<BeaconFactCardCase>().remove(
        factCardId: fact,
        beaconId: place,
        actorUserId: author,
      ),
      isTrue,
    );

/// [copy] starts its own history at revision one with [text]. Its image, if
/// the source had one, is stored again for [owner] with equal bytes.
Future<void> expectOwnSnapshot(
  JsonObject copy, {
  required String owner,
  required String text,
  PhotoFact? photo,
}) async {
  expect(copy['id'], isNot(copy['origin']));
  expect(copy['revision_seq'], 1);
  expect(copy['seq'], 1);
  expect(copy['fact_text'], text);
  expect(copy['revision_text'], text);
  final files = jsonRows(jsonDecode(copy['attachments']! as String));
  if (photo == null) {
    expect(files, isEmpty);
    return;
  }
  final file = files.single;
  expect(file['id'], isNot(photo.file['id']));
  expect(file['imageId'], isNot(photo.file['imageId']));
  expect(file['imageAuthorId'], owner);
  expect(
    await getIt<ImageRepositoryPort>().get(id: file['imageId']! as String),
    photo.bytes,
  );
  expect(copy.toString(), isNot(contains(photo.file['imageId'])));
}

/// Correcting or removing the source Fact never reaches its copy, and
/// correcting the copy never reaches the source. [source] is at its current
/// revision [seq] in [from], and [copy] is its untouched copy in [to].
Future<void> expectIndependentHistories(
  Lifecycle f, {
  required ({String place, String author}) from,
  required String source,
  required int seq,
  required ({String place, String author}) to,
  required String copy,
}) async {
  final facts = getIt<BeaconFactCardCase>();
  final copies = await factSnapshots(f, to.place);
  final corrected = await facts.correct(
    factCardId: source,
    beaconId: from.place,
    actorUserId: from.author,
    baseRevisionSeq: seq,
    newText: 'Changed at the source',
    attachmentsJson: '[]',
  );
  expect(corrected, seq + 1);
  expect(await factSnapshots(f, to.place), copies);
  final sources = await factSnapshots(f, from.place);
  expect(
    sources.where((row) => row['id'] == source).last['fact_text'],
    'Changed at the source',
  );
  expect(
    await facts.correct(
      factCardId: copy,
      beaconId: to.place,
      actorUserId: to.author,
      baseRevisionSeq: 1,
      newText: 'Changed in the copy',
    ),
    2,
  );
  expect(await factSnapshots(f, from.place), sources);
  final changed = await factSnapshots(f, to.place);
  expect(
    changed.where((row) => row['id'] == copy).last['fact_text'],
    'Changed in the copy',
  );
  await unpinFact(from.place, from.author, source);
  expect(await factSnapshots(f, to.place), changed);
}
