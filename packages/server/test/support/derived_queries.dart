import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// What the server searches for each of [requests], a list of
/// `{title, description}`, computed without a database by the probe.
Future<List<String>> derivedQueries(List<Map<String, String>> requests) async {
  final probe = await Process.start(Platform.resolvedExecutable, [
    'test/statement_search/derived_query_probe.dart',
  ]);
  final output = probe.stdout.transform(utf8.decoder).join();
  final errors = probe.stderr.transform(utf8.decoder).join();
  probe.stdin.write(jsonEncode(requests));
  // A probe that does not start never reads its input.
  await probe.stdin.close().catchError((Object _) {});
  expect(await probe.exitCode, 0, reason: await errors);
  final queries = (jsonDecode(await output) as List<Object?>).cast<String>();
  expect(queries, hasLength(requests.length));
  return queries;
}
