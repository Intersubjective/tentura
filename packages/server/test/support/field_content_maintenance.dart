import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:async/async.dart' show StreamSinkTransformer;
import 'package:postgres/messages.dart' show Message, NoticeMessage;
import 'package:stream_channel/stream_channel.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'field_content_fixture.dart';

/// Server-only test binding. Keep the tests independent of the worker API:
/// a different SQL signature or Dart runner only needs a binding here.
final class FieldContentMaintenance {
  const FieldContentMaintenance(this.db);

  final Session db;

  /// Process at most [limit] pending sources in this session, returning the
  /// number processed (zero when drained). Progress survives reconnection.
  /// The proposed SQL entry point is public.backfill_field_content(limit).
  /// It may return a scalar count or a record containing a processed count.
  Future<int> batch(int limit) async {
    late final Result result;
    try {
      result = await db.execute(
        Sql.named('SELECT * FROM public.backfill_field_content(@limit::int)'),
        parameters: {'limit': limit},
      );
    } on ServerException catch (error) {
      if (error.code != '42883' ||
          !error.toString().contains('backfill_field_content')) {
        rethrow;
      }
      fail(
        'Cannot index the next $limit pending sources: the migrated database has no public.backfill_field_content(limit) worker',
      );
    }
    final row = result.single;
    final count = row.length == 1 ? row.single : row.toColumnMap()['processed'];
    expect(
      count,
      isA<int>().having((n) => n, 'processed', inInclusiveRange(0, limit)),
    );
    return count as int;
  }

  // Both source kinds live in public.beacon: kind 0 is a Request and kind
  // 1 a Post. The latter points at its root message. BeaconRepository's
  // postExpiryDueIds also selects kind 1 here; closing changes its status.
  Future<String> _revision() async {
    final columns = await db.execute(r'''
SELECT quote_ident(attname) FROM pg_attribute
WHERE attrelid='public.beacon'::regclass AND NOT attisdropped
  AND attname ~ '(^|_)(revision|rev|version)$'
  AND atttypid IN ('integer'::regtype,'bigint'::regtype)
ORDER BY (attname ~ '(field|lexical|source|search|content)') DESC
''');
    expect(
      columns,
      isNotEmpty,
      reason: 'Each source must carry a persisted content revision',
    );
    return fieldValue<String>(columns.first.single);
  }

  Future<int> revision(String id, {required bool post}) async {
    final column = await _revision();
    final row = (await db.execute(
      Sql.named(
        'SELECT $column FROM public.beacon WHERE id = @id AND kind = @kind',
      ),
      parameters: {'id': id, 'kind': post ? 1 : 0},
    )).single;
    expect(row.single, isA<int>(), reason: 'Source revision is missing');
    return fieldValue<int>(row.single);
  }

  /// Check every stored revision against its live source. Keep xmin too so
  /// rewriting an unchanged document cannot masquerade as an idempotent run.
  Future<Map<String, String>> indexed() async {
    final source = await _revision();
    final storage = await db.execute('''
SELECT quote_ident(t.relname), quote_ident(k.attname), quote_ident(r.attname)
FROM pg_class t JOIN pg_attribute k ON k.attrelid=t.oid AND NOT k.attisdropped
JOIN pg_attribute r ON r.attrelid=t.oid AND NOT r.attisdropped
WHERE t.relnamespace='public'::regnamespace AND t.relkind IN ('r','p')
  AND t.relname ~ '(field|lexical|content|search)'
  AND k.attname IN ('beacon_id','source_id','item_id','document_id')
  AND r.attname ~ '(^|_)(revision|rev|version)\$'
  AND r.atttypid IN ('integer'::regtype,'bigint'::regtype)
ORDER BY (r.attname = '$source') DESC, (r.attname ~ '(source|content)') DESC
''');
    expect(storage, isNotEmpty, reason: 'Missing revisioned Field documents');
    final [table, key, revision] = storage.first;
    final rows = await db.execute('''
SELECT l.$key, l.xmin::text, l.$revision, b.$source
FROM public.$table l LEFT JOIN public.beacon b ON b.id = l.$key
''');
    final result = <String, String>{};
    for (final row in rows) {
      final id = fieldValue<String>(row.first);
      expect(row[2], isA<int>());
      expect(row[2], row[3], reason: 'stale lexical content for $id');
      expect(result, isNot(contains(id)));
      result[id] = fieldValue<String>(row[1]);
    }
    return result;
  }
}

final class FieldBackfillOutput implements Stdout {
  final text = StringBuffer();

  @override
  void write(Object? object) => text.write(object);

  @override
  void writeln([Object? object = '']) => text.writeln(object);

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      text.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => text.writeCharCode(charCode);

  @override
  void add(List<int> data) => text.write(utf8.decode(data));

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.transform(utf8.decoder).forEach(text.write);
  }

  @override
  Future<void> flush() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

StreamChannelTransformer<Message, Message> fieldBackfillNotices(
  List<String> output,
) => StreamChannelTransformer<Message, Message>(
  StreamTransformer<Message, Message>.fromHandlers(
    handleData: (message, sink) {
      if (message is NoticeMessage) {
        output.addAll(message.fields.map((field) => field.text));
      }
      sink.add(message);
    },
  ),
  StreamSinkTransformer<Message, Message>.fromHandlers(
    handleData: (message, sink) => sink.add(message),
  ),
);
