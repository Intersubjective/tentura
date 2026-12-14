@TestOn('vm')
library;

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/contacts/data/repository/contact_import_operation_store.dart';
import 'package:tentura/features/contacts/domain/use_case/contact_import_case.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom_import.dart';

import '../../support/remote_wire_harness.dart';

const ContactImportEntry _anna = (
  contact: (name: 'Anna Kim', emails: ['anna@example.test'], phones: []),
  photo: null,
);
const ContactImportEntry _boris = (
  contact: (name: 'Boris Lane', emails: ['boris@example.test'], phones: []),
  photo: null,
);
const ContactImportEntry _clara = (
  contact: (name: 'Clara James', emails: ['clara@example.test'], phones: []),
  photo: null,
);
const _selection = [_anna, _boris];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a failed import resumes with its saved ID until it expires, and '
      'a successful retry clears the pending ID', () async {
    var now = DateTime.utc(2026);
    final preferences = await SharedPreferences.getInstance();
    await withClock(Clock(() => now), () async {
      await _withImport((submit) async {
        final completed = await submit(_selection, succeeds: true);
        expect(preferences.getKeys(), isEmpty);
        final original = await submit(_selection);
        expect(original, isNot(completed));
        expect(preferences.getKeys(), isNotEmpty);
        final pendingValues = preferences
            .getKeys()
            .map(preferences.get)
            .toList();

        now = now.add(const Duration(hours: 23));
        expect(await submit(_selection), original);

        now = now.add(const Duration(hours: 2));
        final renewed = await submit(_selection);
        expect(
          renewed,
          isNot(original),
          reason: 'A 25-hour-old pending ID must never be sent again',
        );
        expect(
          preferences.getKeys().map(preferences.get),
          isNot(containsAll(pendingValues)),
          reason:
              'The expired entry must be gone even if the new attempt fails',
        );
        expect(await submit(_selection, succeeds: true), renewed);
        expect(preferences.getKeys(), isEmpty);
      });
    });
  });

  final variations = {
    'removing a row': (rows: [_anna], keep: false),
    'adding a row': (rows: [..._selection, _clara], keep: false),
    'changing whether details are kept': (rows: _selection, keep: true),
  };
  for (final MapEntry(key: change, value: variation) in variations.entries) {
    test(
      '$change starts a separate pending import that expires independently',
      () async {
        var now = DateTime.utc(2026);
        await withClock(Clock(() => now), () async {
          await _withImport((submit) async {
            final original = await submit(_selection);
            now = now.add(const Duration(hours: 2));
            final changed = await submit(variation.rows, keep: variation.keep);
            expect(changed, isNot(original));

            now = now.add(const Duration(hours: 23));
            expect(await submit(variation.rows, keep: variation.keep), changed);
            final renewed = await submit(_selection);
            expect(renewed, isNot(anyOf(original, changed)));
          });
        });
      },
    );
  }
}

Future<void> _withImport(
  Future<void> Function(
    Future<String> Function(
      List<ContactImportEntry> entries, {
      bool keep,
      bool succeeds,
    })
    submit,
  )
  body,
) async {
  final sent = <WireSent>[];
  var shouldSucceed = false;
  await withRemoteWire(
    {},
    sent,
    (remote) async {
      await body((entries, {keep = false, succeeds = false}) async {
        shouldSucceed = succeeds;
        // Reopen the import as a user would after a failed attempt.
        final import = ContactImportCase(
          PhantomRepository(remote),
          runOperation: ContactImportOperationStore('Uviewer000001').run,
          preparePhoto: (_) => throw StateError('No contact has a photo'),
          uploadPhoto: (_, _) => throw StateError('No contact has a photo'),
        );
        final count = sent.length;
        final result = import.run(entries, keepContacts: keep);
        if (succeeds) {
          final created = (await result).cast<PhantomImportCreated>();
          expect(created.map((row) => (row.rowIndex, row.id)), [
            for (final (index, _) in entries.indexed) (index, 'PHimport$index'),
          ]);
        } else {
          await expectLater(
            result,
            throwsA(isA<RemoteApiException>()),
          );
        }

        expect(sent, hasLength(count + 1));
        final request = sent.last;
        expect(request.operationName, 'PhantomCreateBatch');
        expect(request.variables['keepContacts'], keep);
        expect(request.variables['rows'], [
          for (final entry in entries) containsPair('name', entry.contact.name),
        ]);
        final id = request.variables['clientOpId'];
        expect(id, allOf(isA<String>(), isNotEmpty));
        return id as String;
      });
    },
    errorFor: (_) => shouldSucceed ? null : wireCodeError(1000),
    responseFor: (request) async => {
      '__typename': 'mutation_root',
      'phantomCreateBatch': {
        '__typename': 'PhantomImportResult',
        'created': [
          for (
            var index = 0;
            index < (request.variables['rows'] as List).length;
            index++
          )
            {
              '__typename': 'PhantomImportCreated',
              'rowIndex': index,
              'id': 'PHimport$index',
              'alreadyOnTentura': false,
            },
        ],
        'existing': <Object?>[],
        'refused': <Object?>[],
      },
    },
  );
}
