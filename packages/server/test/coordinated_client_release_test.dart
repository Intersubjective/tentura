@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tentura_server/env.dart';

import 'support/shipped_client_version.dart';

const compiledFloorTestName =
    'without an override the server enforces its compiled minimum';

Future<void> expectClientReleaseTerminology(Directory locales) async {
  final internalTerm = RegExp('phantom|фантом', caseSensitive: false);
  for (final locale in ['en', 'ru']) {
    final arb = await File.fromUri(
      locales.uri.resolve('app_$locale.arb'),
    ).readAsString();
    final messages = (jsonDecode(arb) as Map<String, dynamic>).entries.where(
      (entry) => !entry.key.startsWith('@') && entry.value is String,
    );
    expect(
      messages.where((entry) => internalTerm.hasMatch(entry.value as String)),
      isEmpty,
      reason: 'User-facing $locale messages use product terminology.',
    );
  }
}

void expectSampleDocumentsClientFloor(File sample) {
  final lines = sample.readAsLinesSync();
  final floorComments = lines.where(
    (line) =>
        line.trimLeft().startsWith('#') &&
        line.contains('kDefaultMinClientVersion, currently '),
  );
  final floorOverrides = lines.where(
    (line) => line.startsWith('# MIN_CLIENT_VERSION='),
  );
  expect(
    {
      'comment': floorComments,
      'override': floorOverrides,
    },
    {
      'comment': [
        contains(
          'kDefaultMinClientVersion, currently $kDefaultMinClientVersion)',
        ),
      ],
      'override': ['# MIN_CLIENT_VERSION=$kDefaultMinClientVersion'],
    },
  );
}

void main() {
  test(
    'the shipped client meets the server minimum version',
    () async {
      await expectClientReleaseTerminology(Directory('../client/l10n'));
      expectShippedClientMeetsServerMinimum();
    },
  );

  test(compiledFloorTestName, () {
    expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
    expect(Env().minClientVersion, kDefaultMinClientVersion);
  });

  test('the sample environment documents the coordinated client floor', () {
    expectSampleDocumentsClientFloor(File('../../.env.example'));
  });
}
