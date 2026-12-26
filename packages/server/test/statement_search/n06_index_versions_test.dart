@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_server/consts/semantic_index_consts.dart';

/// Vectors are stored under these versions, so the server and the measured
/// model must mean the same by them.
void main() {
  Map<String, dynamic> read(String name) =>
      jsonDecode(
            File(
              '../../docs/plans/statement-search/model/$name',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;

  test('the server indexes with the model and background of the manifest', () {
    final versions = jsonEncode(read('manifest.json'));
    expect(versions, contains('"$kEncoderVersion"'));
    expect(versions, contains('"$kBackgroundVersion"'));
  });

  test('the background mean uses the published background queries', () {
    expect(kBackgroundQueries, [
      for (final entry in read('background.json')['entries'] as List)
        (entry as Map<String, dynamic>)['text'],
    ]);
  });
}
