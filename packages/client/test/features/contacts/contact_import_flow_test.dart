@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:intl/message_format.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/contacts/data/service/contact_file_parser.dart';
import 'package:tentura/features/contacts/domain/use_case/contact_import_case.dart';
import 'package:tentura/features/contacts/ui/bloc/contact_import_cubit.dart';
import 'package:tentura/features/contacts/ui/widget/contact_import_sheet.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom_import.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/search_field_expectations.dart';
import '../../support/constellation_composer_screen_harness.dart';
import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../constellation/fixtures/constellation_reference_fixture.dart';
import '../phantoms/fixtures/private_avatar_wire.dart';
import '../../support/typography_expectations.dart';

const _entry = 'Import from contacts…';
const _checklistTitle = 'Import from contacts';
const _import = 'Import';
const _usePhoto = 'Use their photo as my private picture';
const _keepDetails = 'Keep phone/email privately';
const _onMap = 'Already on my map';
const _shortName = 'Al';
const _createdId = 'PH123456789012';
const _secondId = 'PH123456789013';
const _noPhotoId = 'PH123456789014';
const _capRefusal = 'Remove someone not on Tentura yet first.';
const _batch = 'phantomCreateBatch';
const _upload = 'personPrivateAvatarUpload';
const _alreadyOnTentura = 'Already on Tentura — send them an invite yourself.';
const _checkLimit =
    "Couldn't check if they're already on Tentura: daily check limit reached.";
const _alreadyOnTenturaRu = 'Уже в Тентуре — отправьте приглашение сами.';
const _checkLimitRu =
    'Не удалось проверить, есть ли человек в Тентуре: дневной лимит проверок исчерпан.';
const _fixturePath = 'test/features/contacts/fixtures';
final _editingNeeded = RegExp(
  r'\b(edit(?: name)?|too short|at least (?:3|three)|minimum (?:3|three))\b',
  caseSensitive: false,
);
final _russianEditingNeeded = RegExp(
  'коротк|отредакт|исправ|изменить имя|не менее|как минимум|минимум|3 символ',
  caseSensitive: false,
);
final _internalName = RegExp('phantom|фантом', caseSensitive: false);
final _internalContactTerms = RegExp(
  'phantom|placeholder|фантом|заглушка',
  caseSensitive: false,
);

Future<void> _withContactSearch(
  WidgetTester tester,
  Future<void> Function(Finder, _ImportFlow) check,
) async {
  await _withField(tester, _ContactPicker(_searchCsv()), (flow) async {
    await flow.openChecklist();
    final search = _searchField();
    expect(search, findsOneWidget);
    await check(search, flow);
  });
}

_ContactFile _searchCsv() => _ContactFile(
  'contacts.csv',
  utf8.encode('''
Name,E-mail 1 - Value
Joann Fox,joann@example.test
ANNE Stone,anne@example.test
Boris Lane,boris@example.test
'''),
);

// Open the real sheet from the browser without loading the signed-in Field.
Future<void> withContactSearchField(
  WidgetTester tester,
  Future<void> Function(Finder) check,
) async {
  final previous = FilePickerPlatform.instance;
  FilePickerPlatform.instance = _ContactPicker(_searchCsv());
  addTearDown(() => FilePickerPlatform.instance = previous);
  GetIt.I.pushNewScope();
  addTearDown(GetIt.I.popScope);
  GetIt.I.registerSingleton<PhantomRepositoryPort>(_CreatedContacts(const []));
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showContactImportSheet(
                context,
                accountId: 'contact-search',
                activePersonIds: () => const [],
                namesOnMap: () => const [],
                onImported: () async {},
              ),
              child: const Text('Open contacts'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open contacts'));
  await tester.pumpAndSettle();
  await check(_searchField());
}

void main() {
  setUpAll(loadBundledBodyFont);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  _contactChecklistTests();

  group('Contact preview merges shared email addresses', () {
    final duplicateCount = RegExp(
      r'\b2\s+contacts?\b.*\b1\s+duplicat',
      caseSensitive: false,
    );
    final threeContacts = RegExp(r'\b3\s+contacts?\b', caseSensitive: false);
    final places = RegExp(r'\b188\b');
    final englishCap = _contactDetailCapCopy(russian: false);
    final russianCap = _contactDetailCapCopy(russian: true);

    for (final (format, file) in [
      ('vCard', _sharedEmailVCard()),
      (
        'Google CSV',
        _ContactFile(
          'contacts.csv',
          utf8.encode(
            'Name,E-mail 1 - Value\n'
            'Anna Home,anna@example.test\n'
            'Anna Work,anna@example.test\n'
            'Boris Lane,boris@example.test\n',
          ),
        ),
      ),
    ]) {
      testWidgets('$format shows two rows and counts one duplicate', (
        tester,
      ) async {
        await _withField(tester, _ContactPicker(file), (flow) async {
          await flow.openChecklist();
          expect(
            {
              'row checkboxes': _rowChecks().evaluate().length,
              'Anna Home checkbox': _contactCheck(
                'Anna Home',
              ).evaluate().length,
              'Boris Lane checkbox': _contactCheck(
                'Boris Lane',
              ).evaluate().length,
              'Anna Work labels': _contactLabel('Anna Work').evaluate().length,
              'two contacts and one duplicate': find
                  .textContaining(duplicateCount)
                  .hitTestable()
                  .evaluate()
                  .length,
              'three contacts': find
                  .textContaining(threeContacts)
                  .hitTestable()
                  .evaluate()
                  .length,
            },
            {
              'row checkboxes': 2,
              'Anna Home checkbox': 1,
              'Boris Lane checkbox': 1,
              'Anna Work labels': 0,
              'two contacts and one duplicate': 1,
              'three contacts': 0,
            },
          );
        }, existingActiveCount: 12);
      });

      testWidgets('$format flags only the merged contact as a duplicate', (
        tester,
      ) async {
        await _withField(tester, _ContactPicker(file), (flow) async {
          await flow.openChecklist();
          final duplicate = find
              .text(
                lookupL10n(flow.locale).contactImportDuplicate,
              )
              .hitTestable();
          final anna = _contactCheck('Anna Home').first;
          expect(
            (
              duplicate.evaluate().length,
              _controlByLabel(
                duplicate,
                _rowChecks(),
              ).evaluate().contains(anna.evaluate().single),
              _rowFor(
                'Anna Home',
                duplicate,
                others: const ['Boris Lane', 'Anna Work'],
              ).evaluate().length,
              _rowFor(
                'Boris Lane',
                duplicate,
                others: const ['Anna Home', 'Anna Work'],
              ).evaluate().length,
            ),
            (1, true, 1, 0),
            reason: 'The first Anna Home row carries the only duplicate label',
          );
        }, existingActiveCount: 12);
      });

      for (final locale in [const Locale('en'), const Locale('ru')]) {
        testWidgets(
          '$format shows remaining places and the per-contact detail cap '
          'in ${locale.languageCode}',
          (tester) async {
            final l10n = lookupL10n(locale);
            final russian = locale.languageCode == 'ru';
            await _withField(
              tester,
              _ContactPicker(file),
              (flow) async {
                await flow.openPicker(label: l10n.personCreateImportContacts);
                final search = _searchField(russian: russian);
                expect(search, findsOneWidget);
                expect(
                  find.text(l10n.contactImportCapacity(188)).hitTestable(),
                  findsOneWidget,
                );
                final capCopy = russian ? russianCap : englishCap;
                final cap = find.textContaining(capCopy).hitTestable();
                expect(
                  cap,
                  findsOneWidget,
                  reason:
                      'The header states a limit of ten emails and ten phones per person',
                );
                expect(
                  tester.getBottomLeft(cap).dy,
                  lessThanOrEqualTo(tester.getTopLeft(search).dy),
                  reason: 'The detail cap is in the preview header',
                );
              },
              locale: locale,
              existingActiveCount: 12,
            );
          },
        );
        if (locale.languageCode == 'ru') {
          testWidgets(
            '$format exposes the Russian detail cap semantics label',
            (
              tester,
            ) async {
              await _withField(
                tester,
                _ContactPicker(file),
                (flow) async {
                  await flow.openPicker(
                    label: lookupL10n(locale).personCreateImportContacts,
                  );
                  expect(find.bySemanticsLabel(russianCap), findsOneWidget);
                },
                locale: locale,
                existingActiveCount: 12,
              );
            },
          );
        }
      }

      testWidgets(
        '$format exposes the count, duplicate, remaining places and cap as semantics labels',
        (tester) async {
          await _withField(tester, _ContactPicker(file), (flow) async {
            await flow.openChecklist();
            Finder previewLabel(Pattern pattern) => find.descendant(
              of: find.byType(Dialog),
              matching: find.bySemanticsLabel(pattern),
            );
            final duplicateLabel = previewLabel(
              RegExp(
                r'^(?![\s\S]*\b\d+\s+contacts?\b)[\s\S]*duplicat',
                caseSensitive: false,
              ),
            );
            expect(
              {
                'count': previewLabel(duplicateCount).evaluate().length,
                'duplicate': duplicateLabel.evaluate().length,
                'duplicate on Anna Home': _rowFor(
                  'Anna Home',
                  duplicateLabel,
                  others: const ['Boris Lane', 'Anna Work'],
                ).evaluate().length,
                'remaining places': previewLabel(places).evaluate().length,
                'detail cap': previewLabel(englishCap).evaluate().length,
              },
              {
                'count': 1,
                'duplicate': 1,
                'duplicate on Anna Home': 1,
                'remaining places': 1,
                'detail cap': 1,
              },
            );
          }, existingActiveCount: 12);
        },
      );
    }

    testWidgets('checking and clearing the merged row counts it once', (
      tester,
    ) async {
      await _withField(
        tester,
        _ContactPicker(_sharedEmailVCard()),
        (flow) async {
          await flow.openChecklist();
          // Use the first Anna even when the preview still shows both cards.
          final anna = _contactCheck('Anna Home').first;
          int selectedCountLines(int count) => find
              .textContaining(
                RegExp(
                  '\\b2\\s+contacts?\\b.*\\b$count\\s+selected\\b',
                  caseSensitive: false,
                ),
              )
              .hitTestable()
              .evaluate()
              .length;
          final capacityWarning = find.text(
            lookupL10n(flow.locale).contactImportOverCapacity(1),
          );

          await _tap(tester, anna);
          final checked = selectedCountLines(1);
          expect(capacityWarning, findsNothing);
          await _tap(tester, anna);
          final cleared = selectedCountLines(0);
          expect(capacityWarning, findsNothing);
          expect(
            (checked, cleared),
            (1, 1),
            reason: 'The count line shows one selected and then zero selected',
          );
        },
        existingActiveCount: 12,
      );
    });

    testWidgets('importing the merged email-only row sends one person', (
      tester,
    ) async {
      await _withField(
        tester,
        _ContactPicker(_sharedEmailVCard()),
        (flow) async {
          await flow.openChecklist();
          final anna = _contactCheck('Anna Home');
          final annaRows = anna.evaluate().length;
          await _tap(tester, anna.first);
          await flow.submit();

          expect(flow.rows, [
            allOf(
              containsPair('name', 'Anna Home'),
              containsPair('emails', ['anna@example.test']),
            ),
          ]);
          expect(
            annaRows,
            1,
            reason: 'The submitted row represents both cards for Anna Home',
          );
        },
        existingActiveCount: 12,
      );
    });

    testWidgets(
      'importing the merged vCard row sends one person with both phones',
      (
        tester,
      ) async {
        const phones = ['+15555550101', '+15555550102'];
        final file = _sharedEmailVCard(
          firstPhones: [phones.first],
          lastPhones: [phones.last],
        );
        await _withField(tester, _ContactPicker(file), (flow) async {
          await flow.openChecklist();
          await _tap(tester, _toggle(_keepDetails));
          await _tap(tester, _contactCheck('Anna Home').first);
          await flow.submit();

          expect(flow.rows, [
            {
              'name': 'Anna Home',
              'emails': ['anna@example.test'],
              'phones': phones,
            },
          ]);
        }, existingActiveCount: 12);
      },
    );

    testWidgets(
      'a merged vCard import keeps the first ten distinct emails and phones',
      (
        tester,
      ) async {
        final extraEmails = [
          for (var i = 1; i <= 11; i++) 'anna$i@example.test',
        ];
        final phones = [
          for (var i = 101; i <= 112; i++) '+15555550$i',
        ];
        final file = _sharedEmailVCard(
          firstExtraEmails: extraEmails.take(5),
          lastExtraEmails: ['ANNA5@EXAMPLE.TEST', ...extraEmails.skip(5)],
          firstPhones: phones.take(6),
          lastPhones: phones.skip(5),
        );
        await _withField(tester, _ContactPicker(file), (flow) async {
          await flow.openChecklist();
          await _tap(tester, _toggle(_keepDetails));
          await _tap(tester, _contactCheck('Anna Home').first);
          await flow.submit();

          expect(flow.rows, [
            {
              'name': 'Anna Home',
              'emails': ['anna@example.test', ...extraEmails.take(9)],
              'phones': phones.take(10).toList(),
            },
          ]);
        }, existingActiveCount: 12);
      },
    );
  });

  group('Contact preview totals and capacity', () {
    const names = ['Anna Home', 'Boris Lane', 'Nora James'];
    final total = RegExp(r'\b3\s+contacts?\b', caseSensitive: false);
    for (final (format, file) in [
      ('vCard', _names(names)),
      (
        'CSV',
        _ContactFile(
          'contacts.csv',
          utf8.encode('Name\n${names.join('\n')}\n'),
        ),
      ),
    ]) {
      testWidgets(
        '$format shows the total before updating the selected count',
        (
          tester,
        ) async {
          await _withField(tester, _ContactPicker(file), (flow) async {
            await flow.openChecklist();
            final countLine = find.textContaining(total).hitTestable();
            int lines() => countLine.evaluate().length;
            final initialCount = lines();
            final aboveRows =
                initialCount == 1 &&
                tester.getBottomLeft(countLine).dy <
                    tester.getTopLeft(_contactLabel(names.first)).dy;
            expect(_rowChecks(), findsNWidgets(3));
            for (final name in names) {
              expect(_selected(tester, name), isFalse);
            }

            await flow.tick(names[0]);
            await flow.tick(names[1]);
            final selectingTwo = find
                .textContaining(
                  RegExp(
                    r'\b3\s+contacts?\b.*\b2\s+selected\b',
                    caseSensitive: false,
                  ),
                )
                .hitTestable()
                .evaluate()
                .length;
            await flow.tick(names[0]);
            final selectingOne = find
                .textContaining(
                  RegExp(
                    r'\b3\s+contacts?\b.*\b1\s+selected\b',
                    caseSensitive: false,
                  ),
                )
                .hitTestable()
                .evaluate()
                .length;

            expect(flow.batches, isEmpty);
            expect(
              (initialCount, aboveRows, selectingTwo, selectingOne),
              (1, true, 1, 1),
              reason:
                  'One visible line above the rows reports the total and '
                  'tracks both checking and unchecking',
            );
          });
        },
      );
    }

    testWidgets(
      'a namesake with a different email can be imported from the checklist',
      (tester) async {
        const name = 'Анна Волкова';
        const address = 'second@example.test';
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        await _withField(
          tester,
          _ContactPicker(_vCard(const [_Card(name, email: address)])),
          (flow) async {
            await flow.openPicker(label: l10n.personCreateImportContacts);
            expect(_contactLabel(name), findsOneWidget);
            expect(
              _mark(l10n.contactImportOnMap),
              findsNothing,
              reason: 'Only the display name matches the person on the map',
            );
            await flow.tick(name);
            await flow.submit(label: l10n.contactImportAction);
            expect(
              flow.rows.single,
              allOf(
                containsPair('name', name),
                containsPair('emails', [address]),
              ),
            );
          },
          respond: (call) => call.field == 'constellationField'
              ? _fieldAfterContactImport(
                  name,
                  emails: const ['first@example.test'],
                )
              : null,
          locale: locale,
          phoneSurface: true,
        );
      },
    );

    testWidgets(
      'folded file duplicates count once and have their own row label',
      (
        tester,
      ) async {
        final file = _names(['Anna Home', ' anna home', 'Boris Lane']);
        await _withField(
          tester,
          _ContactPicker(file),
          (flow) async {
            await flow.openChecklist();
            expect(_rowChecks(), findsNWidgets(3));
            expect(
              _rowFor(
                'Boris Lane',
                _mark(_onMap),
                others: const ['Anna Home', 'anna home'],
              ),
              findsOneWidget,
            );
            final totalAndDuplicates = find
                .textContaining(
                  RegExp(
                    r'\b2\s+contacts?\b.*\b1\s+duplicat',
                    caseSensitive: false,
                  ),
                )
                .hitTestable();
            final duplicate = find
                .textContaining(
                  RegExp(
                    r'\bduplicat(?:e|ed)\b(?!s)|\brepeated\b',
                    caseSensitive: false,
                  ),
                )
                .hitTestable();
            expect(
              (
                totalAndDuplicates.evaluate().length,
                _rowFor(
                  'anna home',
                  duplicate,
                  others: const ['Boris Lane', 'Anna Home'],
                ).evaluate().length,
              ),
              (1, 1),
              reason:
                  'The repeated spelling is marked and the total counts Anna once',
            );
          },
          existingName: 'Boris Lane',
        );
      },
    );

    testWidgets(
      'an empty Field shows room for 200 contacts on a Russian phone',
      (
        tester,
      ) async {
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        await _withField(
          tester,
          _ContactPicker(_names(names)),
          (flow) async {
            await flow.openPicker(
              label: l10n.personCreateImportContacts,
            );
            expect(
              find.widgetWithText(
                TenturaSheetHeader,
                l10n.contactImportEntry,
              ),
              findsOneWidget,
            );
            expect(_searchField(russian: true), findsOneWidget);
            expect(
              find.text(l10n.contactImportCapacity(200)).hitTestable(),
              findsOneWidget,
            );
          },
          existingActiveCount: 0,
          locale: locale,
        );
      },
    );
    testWidgets(
      'the account limit leaves 50 import places and warns about 10 of 60 selected',
      (tester) async {
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        final names = List.generate(
          60,
          (index) => 'Контакт ${index.toString().padLeft(2, '0')}',
        );
        await _withField(
          tester,
          _ContactPicker(_names(names)),
          (flow) async {
            await flow.openPicker(label: l10n.personCreateImportContacts);
            expect(
              find.text(l10n.contactImportCapacity(50)).hitTestable(),
              findsOneWidget,
            );

            await flow.tickByName(names);
            expect(
              find.text(l10n.contactImportPreview(60, 0, 60)),
              findsOneWidget,
            );
            expect(flow.batches, isEmpty);

            expect(
              find.text(l10n.contactImportOverCapacity(10)).hitTestable(),
              findsOneWidget,
            );
          },
          respond: _raisedPhantomLimit,
          existingActiveCount: 250,
          locale: locale,
        );
      },
    );

    testWidgets('an empty Field with a cap of 300 allows 250 selections', (
      tester,
    ) async {
      final names = List.generate(
        250,
        (index) => 'Contact ${index.toString().padLeft(3, '0')}',
      );
      await _withField(
        tester,
        _ContactPicker(_names(names)),
        (flow) async {
          final l10n = lookupL10n(flow.locale);
          await flow.openChecklist();
          expect(find.text(l10n.contactImportCapacity(300)), findsOneWidget);
          await flow.tickByName(names);
          expect(
            find.text(l10n.contactImportPreview(250, 0, 250)),
            findsOneWidget,
          );
          expect(
            _anyText(
              Iterable.generate(
                250,
                (i) => l10n.contactImportOverCapacity(i + 1),
              ),
            ),
            findsNothing,
          );
          expect(flow.batches, isEmpty);
        },
        respond: _raisedPhantomLimit,
        existingActiveCount: 0,
      );
    });

    testWidgets('checking beyond capacity warns before any import is sent', (
      tester,
    ) async {
      await _withField(
        tester,
        _ContactPicker(_names(names)),
        (flow) async {
          final l10n = lookupL10n(flow.locale);
          await flow.openChecklist();
          expect(
            find.text(l10n.contactImportCapacity(2)).hitTestable(),
            findsOneWidget,
          );
          final warning = find.text(l10n.contactImportOverCapacity(1));
          for (final name in names.take(2)) {
            await flow.tick(name);
          }
          expect(warning, findsNothing);
          await flow.tick(names.last);
          expect(warning.hitTestable(), findsOneWidget);
          await flow.tick(names.last);
          expect(warning, findsNothing);
          expect(flow.batches, isEmpty);
        },
        existingActiveCount: 198,
      );
    });

    testWidgets(
      'a failed limit query leaves the checklist usable without a cap',
      (
        tester,
      ) async {
        await _withField(
          tester,
          _ContactPicker(_names(names)),
          (flow) async {
            final l10n = lookupL10n(flow.locale);
            await flow.openChecklist();
            expect(
              _anyText(Iterable.generate(301, l10n.contactImportCapacity)),
              findsNothing,
            );
            for (final name in names) {
              expect(_contactCheck(name), findsOneWidget);
              await flow.tick(name);
            }
            expect(
              find.text(l10n.contactImportPreview(3, 0, 3)),
              findsOneWidget,
            );
            expect(
              _anyText(
                Iterable.generate(
                  3,
                  (i) => l10n.contactImportOverCapacity(i + 1),
                ),
              ),
              findsNothing,
            );
            expect(flow.batches, isEmpty);
          },
          errorFor: (call) => call.field == 'myEffectiveLimits'
              ? {'message': 'Account limits unavailable'}
              : null,
          existingActiveCount: 250,
        );
      },
    );
  });

  group('Recovering from contact import failures', () {
    const names = ['Anna Kim', 'Boris Lane', 'Nora James'];
    const ids = [_createdId, _secondId, _noPhotoId];

    test(
      'a failed photo leaves all people saved and later photos upload',
      () async {
        final uploads = <String>[];
        final import = ContactImportCase(
          _CreatedContacts(ids),
          runOperation: (_, _, submit) => submit('contacts-with-photos'),
          preparePhoto: (bytes) =>
              ImagePicked(bytes: bytes, fileName: 'photo.jpg'),
          uploadPhoto: (subject, _) async {
            uploads.add(subject.id);
            if (subject.id == _secondId) throw Exception('Photo upload failed');
          },
        );

        final outcomes = await import.run(
          [
            for (final name in names)
              (
                contact: (name: name, emails: <String>[], phones: <String>[]),
                photo: Uint8List.fromList([1]),
              ),
          ],
          keepContacts: false,
        );

        expect(
          outcomes.cast<PhantomImportCreated>().map(
            (row) => (row.rowIndex, row.id),
          ),
          ids.indexed,
        );
        expect(uploads, ids);
      },
    );

    testWidgets(
      'the checklist marks people saved and refreshes the map after a photo error',
      (tester) async {
        final photo = _jpeg(img.ColorRgb8(200, 20, 20));
        await _withField(
          tester,
          _ContactPicker(
            _vCard([for (final name in names) _Card(name, photo: photo)]),
          ),
          (flow) async {
            await flow.openChecklist();
            for (final name in names) {
              await flow.tick(name);
            }
            int mapReads() => flow.wire.calls
                .where(
                  (call) => call.field == 'constellationField',
                )
                .length;
            final readsBefore = mapReads();
            await flow.submit();

            final l10n = lookupL10n(flow.locale);
            expect(
              {
                'uploaded to': flow.wire.uploads.map(_uploadId).toList(),
                'saved notices': find
                    .text(l10n.contactImportOnMap)
                    .evaluate()
                    .length,
                'failure notice': find
                    .text(l10n.contactImportFailed)
                    .evaluate()
                    .length,
                'map refreshed by onImported': mapReads() > readsBefore,
              },
              {
                'uploaded to': ids,
                'saved notices': 3,
                'failure notice': 0,
                'map refreshed by onImported': true,
              },
            );
            for (final name in names) {
              _expectSavedRow(tester, name, l10n, others: names);
            }
          },
          respond: (call) => call.field == _batch
              ? _batchResult(call, created: Map.fromIterables(names, ids))
              : null,
          uploadErrorFor: (call) => _uploadId(call) == _secondId
              ? {'message': 'Photo upload failed'}
              : null,
        );
      },
    );

    testWidgets(
      'the checklist retries only unsaved contacts and uploads each photo once',
      (tester) async {
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        final names = List.generate(
          25,
          (index) => 'Контакт ${(index + 1).toString().padLeft(2, '0')}',
        );
        final ids = List.generate(
          25,
          (index) => 'PH${(index + 1).toString().padLeft(12, '0')}',
        );
        final created = Map.fromIterables(names.take(20), ids.take(20));
        final pending = Map.fromIterables(names.skip(20), ids.skip(20));
        final photo = _jpeg(img.ColorRgb8(200, 20, 20));
        final contacts = [
          for (final (index, name) in names.indexed)
            _Card(
              name,
              email: 'contact${index + 1}@example.test',
              photo: photo,
            ),
        ];
        final expectedRows = [
          for (final contact in contacts)
            allOf(
              containsPair('name', contact.name),
              containsPair('emails', [contact.email!]),
              isNot(contains('email')),
              isNot(contains('phone')),
            ),
        ];
        var submissions = 0;
        await _withField(
          tester,
          _ContactPicker(_vCard(contacts)),
          (flow) async {
            await flow.openPicker(label: l10n.personCreateImportContacts);
            final search = find.widgetWithText(
              TextField,
              l10n.contactImportSearch,
            );
            final options = [
              l10n.contactImportUsePhoto,
              l10n.contactImportKeepDetails,
            ];
            Future<Finder> showContact(String name) async {
              await tester.enterText(search, name.split(' ').last);
              await _settle(tester);
              return _contactCheck(name, options: options);
            }

            for (final name in names.reversed) {
              await _tap(tester, await showContact(name));
            }
            await flow.submit(label: l10n.contactImportAction);
            expect(
              flow.rows,
              orderedEquals(expectedRows),
              reason: 'The first request follows file order',
            );
            expect(
              flow.wire.uploads.map(_uploadId),
              unorderedEquals(created.values),
            );

            final failedNotice = find.text(l10n.contactImportFailed);
            final rowStates = <String, (bool?, bool, bool)>{};
            for (final name in names) {
              final checkbox = tester.widget<Checkbox>(await showContact(name));
              final savedNotice = _rowFor(
                name,
                find.text(l10n.contactImportOnMap),
                others: names.where((other) => other != name).toList(),
              );
              rowStates[name] = (
                checkbox.value,
                checkbox.onChanged != null,
                savedNotice.evaluate().isNotEmpty,
              );
            }
            expect(
              {
                'rows (selected, editable, on map)': rowStates,
                'retry notice': failedNotice.evaluate().length,
                'import enabled':
                    _importButton(label: l10n.contactImportAction).onPressed !=
                    null,
              },
              {
                'rows (selected, editable, on map)': {
                  for (final name in created.keys) name: (false, false, true),
                  for (final name in pending.keys) name: (true, true, false),
                },
                'retry notice': 1,
                'import enabled': true,
              },
            );
            await _tap(tester, find.text(l10n.contactImportAction));
            expect(flow.batches, hasLength(2));
            final [first, second] = flow.batches;
            expect(
              _submittedRows(second),
              orderedEquals(expectedRows.skip(20)),
              reason: 'The retry contains only the final five file contacts',
            );
            expect(second.variables['clientOpId'], isA<String>());
            expect(
              second.variables['clientOpId'],
              isNot(first.variables['clientOpId']),
            );
            expect(
              flow.wire.uploads.skip(20).map(_uploadId),
              unorderedEquals(pending.values),
            );
            expect(flow.wire.uploads.map(_uploadId), unorderedEquals(ids));
            expect(failedNotice, findsNothing);
            for (final name in names) {
              final checkbox = tester.widget<Checkbox>(await showContact(name));
              expect(checkbox.value, isFalse);
              _expectSavedRow(tester, name, l10n, others: names);
            }
          },
          locale: locale,
          respond: (call) {
            if (call.field != _batch) return null;
            if (submissions++ == 0) {
              return _batchResult(
                call,
                created: created,
                refused: {
                  for (final name in pending.keys)
                    name: 'Could not import this contact. Try again.',
                },
              );
            }
            return _batchResult(call, created: pending);
          },
        );
      },
    );
  });

  group('Contact file selection limits and complete submissions', () {
    for (final extension in ['vcf', 'csv']) {
      testWidgets('shows a 5 MB limit for an oversized $extension file', (
        tester,
      ) async {
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        final valid = extension == 'vcf'
            ? _names(['Anna Home']).bytes
            : utf8.encode('Name,Notes\nAnna Home,');
        final bytes = Uint8List(5 * 1024 * 1024 + 1)
          ..fillRange(0, 5 * 1024 * 1024 + 1, 0x78)
          ..setAll(0, valid);
        final picker = _ContactPicker(
          _ContactFile('contacts.$extension', bytes),
        );
        await _withField(tester, picker, (flow) async {
          await flow.openPicker(label: l10n.personCreateImportContacts);
          expect(
            find.text(l10n.contactImportReadFailed, findRichText: true),
            findsNothing,
          );
          expect(find.text(l10n.contactImportSearch), findsNothing);
          expect(find.text('Anna Home'), findsNothing);
          expect(
            find.textContaining(
              RegExp(r'5\s*(?:МБ|MB)', caseSensitive: false),
              findRichText: true,
            ),
            findsOneWidget,
          );
          expect(flow.batches, isEmpty);
        }, locale: locale);
      });

      testWidgets('shows a 1000-contact limit for 1001 $extension contacts', (
        tester,
      ) async {
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        final names = List.generate(1001, (index) => 'Imported person $index');
        final file = extension == 'vcf'
            ? _names(names)
            : _ContactFile(
                'contacts.csv',
                utf8.encode(['Name', ...names].join('\n')),
              );
        await _withField(tester, _ContactPicker(file), (flow) async {
          await flow.openPicker(label: l10n.personCreateImportContacts);
          expect(find.text(l10n.contactImportSearch), findsNothing);
          expect(find.text(names.first), findsNothing);
          expect(
            find.textContaining(
              RegExp(r'1\s?000\s+контакт', caseSensitive: false),
              findRichText: true,
            ),
            findsOneWidget,
          );
          expect(flow.batches, isEmpty);
        }, locale: locale);
      });
    }

    testWidgets('sends both emails and both phone numbers in file order', (
      tester,
    ) async {
      const emails = ['work@example.test', 'home@example.test'];
      const phones = ['+15555550102', '+15555550101'];
      final file = _ContactFile(
        'contacts.vcf',
        utf8.encode(
          [
            'BEGIN:VCARD',
            'VERSION:3.0',
            'FN:Anna Home',
            for (final email in emails) 'EMAIL:$email',
            for (final phone in phones) 'TEL:$phone',
            'END:VCARD',
          ].join('\r\n'),
        ),
      );
      await _withField(tester, _ContactPicker(file), (flow) async {
        await flow.openChecklist();
        await _tap(tester, _toggle(_keepDetails));
        await flow.tick('Anna Home');
        await flow.submit();

        expect(flow.batches.single.variables['keepContacts'], isTrue);
        expect(flow.rows, hasLength(1));
        expect(
          flow.rows.single,
          allOf(
            containsPair('name', 'Anna Home'),
            containsPair('emails', orderedEquals(emails)),
            containsPair('phones', orderedEquals(phones)),
          ),
        );
      });
    });
  });

  test(
    'sends only plural contact details for single-value and empty rows',
    () async {
      const email = 'a@example.test';
      const phone = '+15555550101';
      const rows = <PhantomImportContact>[
        (name: 'Anna Email', emails: [email], phones: []),
        (name: 'Boris Phone', emails: [], phones: [phone]),
        (name: 'Nora Name', emails: [], phones: []),
      ];
      final sent = <WireSent>[];
      await withRemoteWire(
        {
          'PhantomCreateBatch': {
            '__typename': 'mutation_root',
            _batch: {
              '__typename': 'PhantomImportResult',
              'created': [
                for (final (index, _) in rows.indexed)
                  {
                    '__typename': 'PhantomImportCreated',
                    'rowIndex': index,
                    'id': 'PH${index + 1}',
                  },
              ],
              'existing': <Object?>[],
              'refused': <Object?>[],
            },
          },
        },
        sent,
        (remote) async {
          final outcomes = await PhantomRepository(remote).createBatch(
            rows: rows,
            keepContacts: true,
            clientOpId: 'contact-details-import',
          );
          expect(outcomes.whereType<PhantomImportCreated>(), hasLength(3));
          final call = sent.single;
          expect(call.operationName, 'PhantomCreateBatch');
          final submitted = (call.variables['rows']! as List<Object?>)
              .cast<Map<String, Object?>>();
          expect(submitted, hasLength(rows.length));
          expect(
            [
              for (final row in submitted)
                {
                  ...row,
                  'emails': row['emails'] ?? const <String>[],
                  'phones': row['phones'] ?? const <String>[],
                },
            ],
            [
              for (final row in rows)
                {'name': row.name, 'emails': row.emails, 'phones': row.phones},
            ],
          );
        },
      );
    },
  );

  test(
    'a row the server reports as already existing counts as on the map',
    () async {
      const rows = <PhantomImportContact>[
        (name: 'Anna Kim', emails: ['anna@example.test'], phones: []),
        (name: 'Boris Lane', emails: ['boris@example.test'], phones: []),
      ];
      await withRemoteWire(
        {
          'PhantomCreateBatch': {
            '__typename': 'mutation_root',
            _batch: {
              '__typename': 'PhantomImportResult',
              'created': [
                {
                  '__typename': 'PhantomImportCreated',
                  'rowIndex': 1,
                  'id': _secondId,
                  'alreadyOnTentura': false,
                },
              ],
              'existing': [
                {
                  '__typename': 'PhantomImportExisting',
                  'rowIndex': 0,
                  'id': _createdId,
                },
              ],
              'refused': <Object?>[],
            },
          },
        },
        <WireSent>[],
        (remote) async {
          final outcomes = await PhantomRepository(remote).createBatch(
            rows: rows,
            keepContacts: false,
            clientOpId: 'existing-row-import',
          );
          expect(
            [
              for (final outcome in outcomes.cast<PhantomImportCreated>())
                (outcome.rowIndex, outcome.id, outcome.alreadyExisted),
            ]..sort((a, b) => a.$1.compareTo(b.$1)),
            [(0, _createdId, true), (1, _secondId, false)],
          );
        },
      );
    },
  );

  group('Contact match notices after import', () {
    test(
      'a batch requests and preserves each saved contact match answer',
      () async {
        final rows = [
          for (final (index, answer) in const [true, false, null].indexed)
            {
              '__typename': 'PhantomImportCreated',
              'rowIndex': index,
              'id': 'PH${index + 1}',
              'alreadyOnTentura': answer,
            },
        ];
        final contacts = parseVCard(
          _vCard(const [
            _Card('Anna Kim', email: 'anna@example.test'),
            _Card('Boris Lane', email: 'boris@example.test'),
            _Card('Nora James'),
          ]).bytes,
        );
        final sent = <WireSent>[];
        Set<String>? selectedFields;
        await withRemoteWire(
          {
            'PhantomCreateBatch': {
              '__typename': 'mutation_root',
              _batch: {
                '__typename': 'PhantomImportResult',
                'created': rows,
                'existing': <Object?>[],
                'refused': <Object?>[],
              },
            },
          },
          sent,
          (remote) async {
            final cubit = ContactImportCubit(
              ContactImportCase(
                PhantomRepository(remote),
                runOperation: (_, _, submit) => submit('test-import'),
                preparePhoto: (_) => throw StateError('No contact has a photo'),
                uploadPhoto: (_, _) =>
                    throw StateError('No contact has a photo'),
              ),
              contacts,
            );
            try {
              for (final (index, _) in contacts.indexed) {
                cubit.select(index, selected: true);
              }
              expect(await cubit.submit(), isTrue);
              expect(sent.single.operationName, 'PhantomCreateBatch');
              expect(cubit.state.status, ContactImportStatus.ready);
              expect(cubit.state.rows.map((row) => row.created), [
                true,
                true,
                true,
              ]);
              final outcomes = cubit.state.rows
                  .map((row) => row.outcome)
                  .whereType<PhantomImportCreated>();
              expect(
                {
                  'requested match field': selectedFields?.contains(
                    'alreadyOnTentura',
                  ),
                  'saved contacts and answers in checklist order': [
                    for (final outcome in outcomes)
                      (outcome.id, _matchAnswer(outcome)),
                  ],
                },
                {
                  'requested match field': true,
                  'saved contacts and answers in checklist order': [
                    ('PH1', true),
                    ('PH2', false),
                    ('PH3', null),
                  ],
                },
              );
            } finally {
              await cubit.close();
            }
          },
          selectResponse: (query, data) {
            final operation = parseString(
              query,
            ).definitions.whereType<OperationDefinitionNode>().single;
            final created = _selectedField(
              _selectedField(operation.selectionSet, _batch).selectionSet!,
              'created',
            );
            final fields = created.selectionSet!.selections
                .whereType<FieldNode>()
                .map((field) => field.name.value)
                .toSet();
            selectedFields = fields;
            // GraphQL only returns the fields the operation actually selected.
            return {
              ...data,
              _batch: {
                ...data[_batch] as Map<String, Object?>,
                'created': [
                  for (final row in rows)
                    {
                      '__typename': row['__typename'],
                      for (final field in fields) field: row[field],
                    },
                ],
              },
            };
          },
        );
      },
    );

    testWidgets(
      'mixed answers stay with their saved rows and leave the sheet editable',
      (tester) async {
        const matched = 'Anna Kim';
        const limited = 'Boris Lane';
        const unmatched = 'Nora James';
        const next = 'Alex Park';
        await _withField(
          tester,
          _ContactPicker(
            _vCard(const [
              _Card(matched, email: 'anna@example.test'),
              _Card(limited, email: 'boris@example.test'),
              _Card(unmatched, email: 'nora@example.test'),
              _Card(next),
            ]),
          ),
          (flow) async {
            await flow.openChecklist();
            for (final name in [matched, limited, unmatched]) {
              await flow.tick(name);
            }
            final before = _displayedCopy();
            await flow.submit();
            expect(flow.rows.map((row) => row['emails']), [
              ['anna@example.test'],
              ['boris@example.test'],
              ['nora@example.test'],
            ]);
            final l10n = lookupL10n(flow.locale);
            for (final name in [matched, limited, unmatched]) {
              _expectSavedRow(
                tester,
                name,
                l10n,
                others: const [matched, limited, unmatched, next],
              );
            }
            expect(find.text(l10n.contactImportRowRefused), findsNothing);
            expect(find.text(l10n.contactImportCapReached), findsNothing);
            expect(find.text(l10n.contactImportFailed), findsNothing);
            _expectPublicCopySince(before);
            final matches = find.text(_alreadyOnTentura);
            final limits = find.text(_checkLimit);
            expect(
              {
                'match notices': matches.evaluate().length,
                'limit notices': limits.evaluate().length,
                'match notice on $matched': _rowFor(
                  matched,
                  matches,
                  others: const [limited, unmatched, next],
                ).evaluate().length,
                'limit notice on $limited': _rowFor(
                  limited,
                  limits,
                  others: const [matched, unmatched, next],
                ).evaluate().length,
              },
              {
                'match notices': 1,
                'limit notices': 1,
                'match notice on $matched': 1,
                'limit notice on $limited': 1,
              },
            );
            await _revealContact(tester, _contactLabel(next));
            final nextCheckbox = _contactCheck(next);
            expect(nextCheckbox, findsOneWidget);
            expect(tester.widget<Checkbox>(nextCheckbox).onChanged, isNotNull);
          },
          respond: (call) => call.field == _batch
              ? _batchResult(
                  call,
                  created: const {
                    unmatched: _noPhotoId,
                    limited: _secondId,
                    matched: _createdId,
                  },
                  matchAnswers: const {
                    matched: true,
                    limited: null,
                    unmatched: false,
                  },
                )
              : null,
        );
      },
    );

    testWidgets(
      'a saved row without email and a refused row show no match notices',
      (tester) async {
        const noEmail = 'Nora James';
        const refused = 'Boris Lane';
        const matched = 'Anna Kim';
        await _withField(
          tester,
          _ContactPicker(
            _vCard(const [
              _Card(noEmail),
              _Card(refused, email: 'boris@example.test'),
              _Card(matched, email: 'anna@example.test'),
            ]),
          ),
          (flow) async {
            await flow.openChecklist();
            for (final name in [noEmail, refused, matched]) {
              await flow.tick(name);
            }
            await flow.submit();
            final l10n = lookupL10n(flow.locale);
            expect(flow.rows.first, isNot(contains('email')));
            expect(flow.rows.first['emails'], anyOf(isNull, isEmpty));
            _expectSavedRow(
              tester,
              noEmail,
              l10n,
              others: const [refused, matched],
            );
            expect(
              _rowFor(
                refused,
                find.text(l10n.contactImportCapReached),
                others: const [noEmail, matched],
              ),
              findsOneWidget,
            );
            expect(find.text(_checkLimit), findsNothing);
            final notice = find.text(_alreadyOnTentura);
            expect(notice, findsOneWidget);
            expect(
              _rowFor(matched, notice, others: const [noEmail, refused]),
              findsOneWidget,
            );
          },
          respond: (call) => call.field == _batch
              ? _batchResult(
                  call,
                  created: const {noEmail: _createdId, matched: _secondId},
                  refused: const {refused: _capRefusal},
                  matchAnswers: const {noEmail: null, matched: true},
                )
              : null,
        );
      },
    );

    for (final (language, placeholder, registered, notice, limitNotice)
        in const [
          ('en', 'Anna Kim', 'Boris Lane', _alreadyOnTentura, _checkLimit),
          ('ru', 'Анна Ким', 'Борис Лейн', _alreadyOnTenturaRu, _checkLimitRu),
        ]) {
      testWidgets(
        'contact import shows the account notice only for a registered account in $language',
        (tester) async {
          const placeholderEmail = 'anna@example.com';
          const registeredEmail = 'boris@example.com';
          final locale = Locale(language);
          final l10n = lookupL10n(locale);
          // The paired PostgreSQL baseline supplies both real mutation results.
          // Standalone widget runs exercise the same wire contract.
          final responseDirectory =
              Platform.environment['TENTURA_TEST_CONTACT_IMPORT_RESPONSES'];
          final options = [
            l10n.contactImportUsePhoto,
            l10n.contactImportKeepDetails,
          ];
          final accountNotice = find.text(notice);
          await _withField(
            tester,
            _ContactPicker(
              _vCard([
                _Card(placeholder, email: placeholderEmail),
                _Card(registered, email: registeredEmail),
              ]),
            ),
            (flow) async {
              await flow.openPicker(label: l10n.personCreateImportContacts);
              final checkbox = _contactCheck(placeholder, options: options);
              await _tap(tester, checkbox);
              await flow.submit(label: l10n.contactImportAction);
              expect(flow.rows.single['emails'], [placeholderEmail]);
              expect(find.text(placeholder), findsOneWidget);
              expect(checkbox, findsOneWidget);
              expect(tester.widget<Checkbox>(checkbox).onChanged, isNull);
              final noticesAfterPlaceholderImport = accountNotice
                  .evaluate()
                  .length;

              await _tap(tester, _contactCheck(registered, options: options));
              await _tap(tester, find.text(l10n.contactImportAction));
              expect(flow.batches, hasLength(2));
              expect(
                _submittedRows(flow.batches.last).single['emails'],
                [registeredEmail],
              );
              _expectSavedRow(tester, registered, l10n, others: [placeholder]);
              expect(
                _rowFor(registered, accountNotice, others: [placeholder]),
                findsOneWidget,
              );
              expect(find.text(limitNotice), findsNothing);
              expect(noticesAfterPlaceholderImport, 0);
              expect(accountNotice, findsOneWidget);
            },
            respond: (call) {
              if (call.field != _batch) return null;
              final row = _submittedRows(call).single;
              final name = row['name']! as String;
              expect(name, anyOf(placeholder, registered));
              final matched = name == registered;
              if (responseDirectory != null) {
                final file = matched ? 'registered.json' : 'placeholder.json';
                return jsonDecode(
                      File('$responseDirectory/$file').readAsStringSync(),
                    )
                    as Map<String, Object?>;
              }
              return _batchResult(
                call,
                created: {name: matched ? _secondId : _createdId},
                matchAnswers: {name: matched},
              );
            },
            locale: locale,
          );
        },
      );
    }

    for (final (answer, description, message, otherMessage) in const [
      (true, 'an existing account', _alreadyOnTenturaRu, _checkLimitRu),
      (null, 'the daily check limit', _checkLimitRu, _alreadyOnTenturaRu),
    ]) {
      testWidgets(
        'Russian phone checklist shows $description on the saved row',
        (tester) async {
          const name = 'Анна Ким';
          const other = 'Борис Лейн';
          const locale = Locale('ru');
          final l10n = lookupL10n(locale);
          await _withField(
            tester,
            _ContactPicker(
              _vCard(const [
                _Card(name, email: 'anna@example.test'),
                _Card(other),
              ]),
            ),
            (flow) async {
              await flow.openPicker(label: l10n.personCreateImportContacts);
              final options = [
                l10n.contactImportUsePhoto,
                l10n.contactImportKeepDetails,
              ];
              await _tap(tester, _contactCheck(name, options: options));
              final before = _displayedCopy();
              await flow.submit(label: l10n.contactImportAction);
              _expectSavedRow(tester, name, l10n, others: const [other]);
              expect(find.text(l10n.contactImportFailed), findsNothing);
              expect(find.text(otherMessage), findsNothing);
              _expectPublicCopySince(before);
              final notice = find.text(message);
              expect(notice, findsOneWidget);
              expect(
                _rowFor(name, notice, others: const [other]),
                findsOneWidget,
              );
            },
            respond: (call) => call.field == _batch
                ? _batchResult(
                    call,
                    created: const {name: _createdId},
                    matchAnswers: {name: answer},
                  )
                : null,
            locale: locale,
          );
        },
      );
    }
  });

  group('Importing people from a contact file', () {
    testWidgets(
      'the vCard opens one unchecked row per contact with no select-all',
      (
        tester,
      ) async {
        final file = _ContactFile.fixture('vcard_address_book.vcf');
        final parsed = parseVCard(file.bytes);
        expect(parsed, hasLength(3));

        await _withField(tester, _ContactPicker(file), (flow) async {
          await flow.openChecklist();

          expect(_rowChecks(), findsNWidgets(parsed.length));
          expect(
            _rowChecks().evaluate().map(
              (row) => (row.widget as Checkbox).value,
            ),
            everyElement(isFalse),
          );
          for (final contact in parsed.where(
            (contact) => contact.name.isNotEmpty,
          )) {
            expect(_contactCheck(contact.name), findsOneWidget);
          }
          final selectAll = RegExp(
            r'\b(select|check|tick)\s+all\b',
            caseSensitive: false,
          );
          expect(find.textContaining(selectAll), findsNothing);
          expect(find.bySemanticsLabel(selectAll), findsNothing);
          expect(_importButton().onPressed, isNull);
          expect(flow.batches, isEmpty);
        });
      },
    );

    for (final language in ['en', 'ru']) {
      testWidgets(
        'cancelling the $language file picker leaves the checklist closed',
        (
          tester,
        ) async {
          final copy = _ImportCopy(language);
          await _withField(tester, _ContactPicker(null), (flow) async {
            await flow.openAddPerson();
            final before = _displayedCopy();
            await flow.openPicker(
              label: copy.label(_entry),
              fromAddPerson: true,
            );

            expect(_rowChecks(), findsNothing);
            expect(_searchField(russian: language == 'ru'), findsNothing);
            expect(find.text(copy.label(_usePhoto)), findsNothing);
            expect(find.text(copy.label(_keepDetails)), findsNothing);
            expect(flow.batches, isEmpty);
            copy.expectLocalized(
              _displayedCopy().difference(before),
              stage: 'cancelled file picker',
              fixtureValues: const {},
            );
          }, locale: Locale(language));
        },
      );
    }

    testWidgets(
      'Clear restores case-insensitively filtered contacts without losing selection',
      (
        tester,
      ) async {
        await _withContactSearch(tester, (search, flow) async {
          expect(_rowChecks(), findsNWidgets(3));
          await flow.tick('Boris Lane');
          expect(_selected(tester, 'Boris Lane'), isTrue);
          final semantics = tester.ensureSemantics();
          final journey = SearchClearJourney(tester, search);
          final emptyLabel = tester.getSemantics(searchEditable(search)).label;
          await tester.enterText(search, 'aNn');
          await _settle(tester);
          expect(_rowChecks(), findsNWidgets(2));
          expect(_contactCheck('Joann Fox'), findsOneWidget);
          expect(_contactCheck('ANNE Stone'), findsOneWidget);
          expect(_contactCheck('Boris Lane'), findsNothing);

          final typedLabel = tester.getSemantics(searchEditable(search)).label;
          await journey.tap();
          await _settle(tester);
          expect(_rowChecks(), findsNWidgets(3));
          expect(_selected(tester, 'Boris Lane'), isTrue);
          expect(_selected(tester, 'Joann Fox'), isFalse);
          expect(_selected(tester, 'ANNE Stone'), isFalse);
          expect(flow.batches, isEmpty);
          journey.expectReset();
          expect(
            [emptyLabel, typedLabel],
            ['Search contacts', 'Search contacts'],
          );
          semantics.dispose();
        });
      },
    );

    for (final (name, partial, source) in const [
      ('mIRA Lane', 'Mira', 'a person without an account'),
      ('sAM Reed', 'Sam', 'a contact with an account'),
    ]) {
      testWidgets('an exact name match for $source is marked locally', (
        tester,
      ) async {
        final file = _names(['  $name  ', partial, 'Nora James']);
        await _withField(tester, _ContactPicker(file), (flow) async {
          await flow.openAddPerson();
          final callsBeforePicking = flow.wire.calls.length;
          await flow.openChecklist(fromAddPerson: true);

          final mark = _mark(_onMap);
          expect(_contactLabel(partial), findsOneWidget);
          expect(_contactLabel('Nora James'), findsOneWidget);
          expect(
            _rowFor(name, mark, others: [partial, 'Nora James']),
            findsOneWidget,
          );
          expect(mark, findsOneWidget);
          final calls = flow.wire.calls.skip(callsBeforePicking);
          expect(calls, hasLength(1), reason: 'Matching uses the loaded Field');
          final limits = calls.single;
          expect(limits.field, 'myEffectiveLimits');
          expect(limits.isMutation, isFalse);
          expect(limits.path, '/api/v2/graphql');
          expect(limits.variables, isEmpty);
          expect(limits.file, isNull);
        });
      });
    }

    testWidgets(
      'a selected short name blocks import until the corrected name is submitted',
      (
        tester,
      ) async {
        await _withField(
          tester,
          _ContactPicker(_names([_shortName, 'Nora James'])),
          (
            flow,
          ) async {
            await flow.openChecklist();
            await flow.tick(_shortName);
            expect(_selected(tester, _shortName), isTrue);
            expect(
              _rowFor(_shortName, _editingMark(), others: const ['Nora James']),
              findsOneWidget,
            );
            expect(_importButton().onPressed, isNull);
            expect(flow.batches, isEmpty);

            await _editName(tester, _shortName, '  Alex  ');
            expect(_contactCheck('Alex'), findsOneWidget);
            expect(
              _rowFor('Alex', _editingMark(), others: const ['Nora James']),
              findsNothing,
            );
            expect(_importButton().onPressed, isNotNull);
            await flow.submit();
            expect(flow.rows.single['name'], 'Alex');
          },
        );
      },
    );

    testWidgets('import trims and limits a long name to 32 characters', (
      tester,
    ) async {
      const longName = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmn';
      await _withField(tester, _ContactPicker(_names(['  $longName  '])), (
        flow,
      ) async {
        await flow.openChecklist();
        // The checklist may display the full name or its import-ready prefix.
        final row = _controlByLabel(
          find.textContaining(longName.substring(0, 32)),
          _rowChecks(),
        );
        await _tap(tester, row);
        await flow.submit();
        expect(flow.rows.single['name'], longName.substring(0, 32));
      });
    });

    for (final keep in [false, true]) {
      testWidgets(
        'plural contact details are sent for selected rows with private keeping ${keep ? 'on' : 'off'}',
        (
          tester,
        ) async {
          final file = _vCard(const [
            _Card(
              'Anna Home',
              email: 'anna@example.test',
              phone: '+15551111111',
            ),
            _Card(
              'Boris Work',
              email: 'boris@example.test',
              phone: '+15552222222',
            ),
            _Card(
              'Nora Home',
              email: 'nora@example.test',
              phone: '+15553333333',
            ),
          ]);
          await _withField(tester, _ContactPicker(file), (flow) async {
            await flow.openChecklist();
            expect(_toggleValue(tester, _keepDetails), isFalse);
            if (keep) {
              await _tap(tester, _toggle(_keepDetails));
              expect(_toggleValue(tester, _keepDetails), isTrue);
            }
            await flow.tick('Anna Home');
            await flow.tick('Nora Home');
            await flow.submit();

            expect(flow.batches.single.variables['keepContacts'], keep);
            expect(
              flow.rows,
              unorderedEquals([
                {
                  'name': 'Anna Home',
                  'emails': ['anna@example.test'],
                  'phones': ['+15551111111'],
                },
                {
                  'name': 'Nora Home',
                  'emails': ['nora@example.test'],
                  'phones': ['+15553333333'],
                },
              ]),
            );
            expect(flow.wire.uploads, isEmpty);
          });
        },
      );
    }

    testWidgets(
      'turning off the private photo option skips an available photo',
      (
        tester,
      ) async {
        final photo = _ContactFile.fixture('contact_photo.jpg').bytes;
        final file = _vCard([
          _Card('Nora James', photo: photo),
        ]);
        await _withField(tester, _ContactPicker(file), (flow) async {
          await flow.openChecklist();
          expect(_toggleValue(tester, _usePhoto), isTrue);
          await _tap(tester, _toggle(_usePhoto));
          expect(_toggleValue(tester, _usePhoto), isFalse);
          await flow.tick('Nora James');
          await flow.submit();

          expect(flow.rows.single['name'], 'Nora James');
          expect(flow.wire.uploads, isEmpty);
        });
      },
    );

    testWidgets(
      'only selected photos upload, one at a time, after the batch reply',
      (
        tester,
      ) async {
        final batchReply = Completer<void>();
        final firstUploadReply = Completer<void>();
        final firstPhoto = _jpeg(img.ColorRgb8(200, 10, 10));
        final secondPhoto = _jpeg(img.ColorRgb8(10, 10, 200));
        final file = _vCard([
          _Card('Unchecked', photo: firstPhoto),
          _Card('Nora James', photo: firstPhoto),
          const _Card('Boris Lane'),
          _Card('Alice Park', photo: secondPhoto),
        ]);
        var startedUploads = 0;
        await _withField(
          tester,
          _ContactPicker(file),
          (flow) async {
            try {
              await flow.openChecklist();
              expect(_toggleValue(tester, _usePhoto), isTrue);
              for (final name in ['Nora James', 'Boris Lane', 'Alice Park']) {
                await flow.tick(name);
              }
              await flow.submit(settle: false);
              await _pumpUntil(
                tester,
                () => flow.batches.isNotEmpty,
                'the batch request',
              );
              expect(
                flow.rows.map((row) => row['name']),
                unorderedEquals(['Nora James', 'Boris Lane', 'Alice Park']),
              );
              expect(flow.wire.uploads, isEmpty);

              batchReply.complete();
              await _pumpUntil(
                tester,
                () => flow.wire.uploads.isNotEmpty,
                'the first private upload',
              );
              await tester.pump(const Duration(milliseconds: 200));
              expect(
                flow.wire.uploads,
                hasLength(1),
                reason: 'The first HTTP reply is still pending',
              );
              firstUploadReply.complete();
              await _pumpUntil(
                tester,
                () => flow.wire.uploads.length >= 2,
                'the second private upload',
              );
              await _settle(tester);

              expect(flow.wire.uploads, hasLength(2));
              final uploadsById = {
                for (final call in flow.wire.uploads) _uploadId(call): call,
              };
              expect(
                uploadsById.keys,
                unorderedEquals([_createdId, _secondId]),
              );
              _expectPhoto(uploadsById[_createdId]!, red: true);
              _expectPhoto(uploadsById[_secondId]!, red: false);
            } finally {
              if (!batchReply.isCompleted) batchReply.complete();
              if (!firstUploadReply.isCompleted) firstUploadReply.complete();
            }
          },
          respond: (call) async {
            if (call.field == _batch) {
              await batchReply.future;
              return _batchResult(
                call,
                created: const {
                  'Alice Park': _secondId,
                  'Boris Lane': _noPhotoId,
                  'Nora James': _createdId,
                },
              );
            }
            if (call.field == _upload && ++startedUploads == 1) {
              await firstUploadReply.future;
            }
            return null;
          },
        );
      },
    );

    testWidgets(
      'a partial batch reply marks the created row and explains the refused row',
      (
        tester,
      ) async {
        final photo = _ContactFile.fixture('contact_photo.jpg').bytes;
        final file = _vCard([
          _Card('Unchecked', photo: photo),
          _Card('Nora James', photo: photo),
          _Card('Boris Lane', photo: photo),
        ]);
        await _withField(
          tester,
          _ContactPicker(file),
          (flow) async {
            await flow.openChecklist();
            await flow.tick('Nora James');
            await flow.tick('Boris Lane');
            await flow.submit();

            expect(
              flow.rows.map((row) => row['name']),
              unorderedEquals(['Nora James', 'Boris Lane']),
            );
            final mark = _mark(_onMap);
            expect(mark, findsOneWidget);
            expect(
              _rowFor(
                'Boris Lane',
                mark,
                others: const ['Nora James', 'Unchecked'],
              ),
              findsOneWidget,
            );
            expect(
              _rowFor(
                'Nora James',
                find.text(_capRefusal),
                others: const ['Boris Lane', 'Unchecked'],
              ),
              findsOneWidget,
            );
            expect(_uploadId(flow.wire.uploads.single), _createdId);
          },
          respond: (call) => call.field == _batch
              ? _batchResult(
                  call,
                  created: const {'Boris Lane': _createdId},
                  refused: const {'Nora James': _capRefusal},
                )
              : null,
        );
      },
    );

    for (final (language, capReached) in const [
      ('en', false),
      ('en', true),
      ('ru', false),
      ('ru', true),
    ]) {
      final result = capReached ? 'a refused row' : 'a successful import';
      testWidgets(
        'the $language contact import uses catalog copy through validation and $result',
        (
          tester,
        ) async {
          const existing = 'mIRA Lane';
          const corrected = 'Alex';
          const refused = 'Nora James';
          const noMatch = 'zzzz';
          final photo = _ContactFile.fixture('contact_photo.jpg').bytes;
          final file = _vCard([
            const _Card(existing),
            _Card(_shortName, photo: photo),
            const _Card(refused),
          ]);
          final batchReply = Completer<void>();
          final photoReply = Completer<void>();
          await _withField(
            tester,
            _ContactPicker(file),
            (flow) async {
              try {
                await flow.openAddPerson();
                final surroundingCopy = _displayedCopy();
                final copy = _ImportCopy(language);
                final usersAndFile = {
                  existing,
                  _shortName,
                  corrected,
                  refused,
                  noMatch,
                  file.name,
                };
                void checkCopy(String stage) {
                  copy.expectLocalized(
                    _displayedCopy()
                        .difference(surroundingCopy)
                        .difference(usersAndFile),
                    stage: stage,
                    fixtureValues: usersAndFile,
                  );
                  expect(find.bySemanticsLabel(_internalName), findsNothing);
                }

                await flow.openPicker(
                  label: copy.label(_entry),
                  fromAddPerson: true,
                );
                final options = _englishOptions.map(copy.label).toList();
                final importLabel = copy.label(_import);
                final mapMark = _mark(copy.label(_onMap));
                for (final label in [...options, importLabel]) {
                  expect(find.text(label), findsOneWidget);
                }
                expect(
                  _rowFor(
                    existing,
                    mapMark,
                    others: const [_shortName, refused],
                  ),
                  findsOneWidget,
                );
                final search = _searchField(russian: language == 'ru');
                expect(search, findsOneWidget);
                checkCopy('initial checklist');
                for (final label in options) {
                  await _tap(tester, _toggle(label));
                  checkCopy('changed privacy option');
                  await _tap(tester, _toggle(label));
                }

                await tester.enterText(search, noMatch);
                await _settle(tester);
                expect(_contactLabel(refused), findsNothing);
                checkCopy('search with no matching contacts');
                await tester.enterText(search, '');
                await _settle(tester);

                await _tap(tester, _contactCheck(_shortName, options: options));
                final editingMark = _editingMark(russian: language == 'ru');
                expect(
                  _rowFor(
                    _shortName,
                    editingMark,
                    others: const [existing, refused],
                  ),
                  findsOneWidget,
                );
                expect(_importButton(label: importLabel).onPressed, isNull);
                checkCopy('selected short name');
                await _editName(
                  tester,
                  _shortName,
                  corrected,
                  editTooltip: () => copy.label('Edit name'),
                  afterOpen: () => checkCopy('name editor'),
                );
                expect(_contactLabel(corrected), findsOneWidget);
                expect(
                  _rowFor(
                    corrected,
                    editingMark,
                    others: const [existing, refused],
                  ),
                  findsNothing,
                );
                checkCopy('corrected name');
                await _tap(tester, _contactCheck(refused, options: options));

                await flow.submit(label: importLabel, settle: false);
                await _pumpUntil(
                  tester,
                  () => flow.batches.isNotEmpty,
                  'the pending import request',
                );
                checkCopy('import in progress');
                batchReply.complete();
                await _pumpUntil(
                  tester,
                  () => flow.wire.uploads.isNotEmpty,
                  'the pending private avatar upload',
                );
                checkCopy('photo upload in progress');
                photoReply.complete();
                await _settle(tester);

                expect(_uploadId(flow.wire.uploads.single), _createdId);
                if (capReached) {
                  final refusal = find.text(copy.label(_capRefusal));
                  expect(
                    _rowFor(
                      refused,
                      refusal,
                      others: const [existing, corrected],
                    ),
                    findsOneWidget,
                  );
                  expect(
                    _rowFor(
                      corrected,
                      mapMark,
                      others: const [existing, refused],
                    ),
                    findsOneWidget,
                  );
                }
                if (language == 'ru') {
                  expect(find.text(_capRefusal), findsNothing);
                }
                checkCopy(result);
              } finally {
                if (!batchReply.isCompleted) batchReply.complete();
                if (!photoReply.isCompleted) photoReply.complete();
              }
            },
            respond: (call) async {
              if (call.field == _batch) {
                await batchReply.future;
                return _batchResult(
                  call,
                  created: {
                    corrected: _createdId,
                    if (!capReached) refused: _secondId,
                  },
                  refused: {if (capReached) refused: _capRefusal},
                );
              }
              if (call.field == _upload) await photoReply.future;
              return null;
            },
            locale: Locale(language),
          );
        },
      );
    }

    test(
      'the import action, options, map status and refusal have matching catalog entries',
      () {
        final copy = _ImportCopy('ru');
        final labels = [
          _entry,
          _checklistTitle,
          _import,
          ..._englishOptions,
          _onMap,
          _capRefusal,
        ];
        expect(
          labels.where((label) => copy._labelsFor(label).isEmpty),
          isEmpty,
          reason: 'Each label needs a shared catalog key and Russian copy',
        );
      },
    );
  });
}

FieldNode _selectedField(SelectionSetNode selection, String name) => selection
    .selections
    .whereType<FieldNode>()
    .singleWhere((field) => field.name.value == name);

Object? _matchAnswer(PhantomImportCreated outcome) {
  try {
    return (outcome as dynamic).alreadyOnTentura as bool?;
    // Report a missing answer separately from a genuine null response.
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    return 'no match answer in the saved outcome';
  }
}

void _expectSavedRow(
  WidgetTester tester,
  String name,
  L10n l10n, {
  required List<String> others,
}) {
  final options = [l10n.contactImportUsePhoto, l10n.contactImportKeepDetails];
  final checkbox = _contactCheck(name, options: options);
  expect(checkbox, findsOneWidget);
  expect(tester.widget<Checkbox>(checkbox).onChanged, isNull);
  expect(
    _rowFor(
      name,
      find.text(l10n.contactImportOnMap),
      others: others.where((other) => other != name).toList(),
    ),
    findsOneWidget,
  );
}

void _expectPublicCopySince(Set<String> before) {
  expect(
    _displayedCopy().difference(before).where(_internalContactTerms.hasMatch),
    isEmpty,
  );
}

final class _CreatedContacts extends Fake implements PhantomRepositoryPort {
  _CreatedContacts(this.ids);

  final List<String> ids;

  @override
  Future<List<PhantomImportOutcome>> createBatch({
    required List<PhantomImportContact> rows,
    required bool keepContacts,
    required String clientOpId,
  }) async => [
    for (final (index, id) in ids.indexed)
      PhantomImportCreated(index, id, alreadyOnTentura: null),
  ];
}

void _contactChecklistTests() {
  group('Contact checklist details and eligibility', () {
    for (final language in ['en', 'ru']) {
      final locale = Locale(language);
      final l10n = lookupL10n(locale);
      for (final extension in ['vcf', 'csv']) {
        final format = extension == 'vcf' ? 'vCard' : 'Google CSV';
        final variant = '$format at phone width in $language';
        testWidgets(
          'a named row previews its first email and phone in $variant',
          (
            tester,
          ) async {
            const name = 'Anna Lane';
            const email = 'work@example.test';
            const phone = '+15555550101';
            const secondEmail = 'home@example.test';
            const secondPhone = '+15555550102';
            final file = extension == 'vcf'
                ? _ContactFile(
                    'contacts.vcf',
                    utf8.encode('''
BEGIN:VCARD
VERSION:3.0
FN:$name
EMAIL:$email
EMAIL:$secondEmail
TEL:$phone
TEL:$secondPhone
END:VCARD
'''),
                  )
                : _ContactFile(
                    'contacts.csv',
                    utf8.encode(
                      'Name,E-mail 1 - Value,E-mail 2 - Value,Phone 1 - Value,Phone 2 - Value\n'
                      '$name,$email,$secondEmail,$phone,$secondPhone\n',
                    ),
                  );
            await _withField(
              tester,
              _ContactPicker(file),
              (flow) async {
                await flow.openPicker(label: l10n.personCreateImportContacts);
                await _revealContact(tester, _contactLabel(name));
                expect(
                  find.textContaining(email, findRichText: true),
                  findsWidgets,
                );
                expect(
                  find.textContaining(phone, findRichText: true),
                  findsWidgets,
                );
                expect(find.textContaining(secondEmail), findsNothing);
                expect(find.textContaining(secondPhone), findsNothing);
                expect(flow.batches, isEmpty);
              },
              locale: locale,
              phoneSurface: true,
            );
          },
        );

        testWidgets('an email-only row shows its address in $variant', (
          tester,
        ) async {
          const email = 'solo@example.test';
          final file = extension == 'vcf'
              ? _vCard(const [_Card('', email: email)])
              : _ContactFile(
                  'contacts.csv',
                  utf8.encode(
                    'Name,E-mail 1 - Value\n,$email\n',
                  ),
                );
          await _withField(
            tester,
            _ContactPicker(file),
            (flow) async {
              await flow.openPicker(label: l10n.personCreateImportContacts);
              // The add-person draft stays mounted beneath the checklist.
              final checklist = find.byType(CustomScrollView).hitTestable();
              Finder inChecklist(Finder matching) =>
                  find.descendant(of: checklist, matching: matching);
              final address = inChecklist(
                find.textContaining(email, findRichText: true),
              );
              bool isBlankName(Widget widget) =>
                  widget is TextField &&
                  widget.decoration?.labelText == l10n.personCreateName &&
                  (widget.controller?.text.isEmpty ?? false);
              final blankName = inChecklist(
                find.byWidgetPredicate(
                  isBlankName,
                  description: 'blank Name field',
                ),
              );
              // Reveal the row even if it incorrectly renders an empty editor
              // instead of the address.
              final rowContent = inChecklist(
                find.byWidgetPredicate(
                  (widget) =>
                      isBlankName(widget) ||
                      (widget is RichText &&
                          widget.text.toPlainText().contains(email)),
                  description: 'the email-only row content',
                ),
              );
              await _revealContact(tester, rowContent.first);
              expect(address, findsWidgets);
              expect(blankName, findsNothing);
            },
            locale: locale,
            phoneSurface: true,
          );
        });

        testWidgets(
          extension == 'vcf'
              ? 'the private photo option is enabled only with a photo in $variant'
              : 'no photos means no enabled private photo option in $variant',
          (
            tester,
          ) async {
            const name = 'Anna Lane';
            final withoutPhoto = _contactExport(extension, const [_Card(name)]);
            final withPhoto = extension == 'vcf'
                ? _vCard([
                    _Card(
                      name,
                      photo: _ContactFile.fixture('contact_photo.jpg').bytes,
                    ),
                  ])
                : null;
            final picker = _ContactPicker(withPhoto ?? withoutPhoto);
            await _withField(
              tester,
              picker,
              (flow) async {
                await flow.openPicker(label: l10n.personCreateImportContacts);
                if (withPhoto != null) {
                  final option = _toggle(l10n.contactImportUsePhoto);
                  expect(option, findsOneWidget);
                  expect(tester.widget<Switch>(option).onChanged, isNotNull);
                  await flow.closeContactChecklist();
                  picker.file = withoutPhoto;
                  await flow.reopenContactPicker();
                }
                expect(_searchField(russian: language == 'ru'), findsOneWidget);
                final switchLabel = find.text(l10n.contactImportUsePhoto);
                if (switchLabel.evaluate().isNotEmpty) {
                  expect(
                    tester
                        .widget<Switch>(_toggle(l10n.contactImportUsePhoto))
                        .onChanged,
                    isNull,
                  );
                }
                // A photo-less contact must still be importable.
                await _revealContact(tester, _contactLabel(name));
                await _tap(tester, _contactCheck(name));
                await flow.submit(label: l10n.contactImportAction);
                expect(flow.rows.single['name'], name);
                expect(flow.wire.uploads, isEmpty);
              },
              locale: locale,
              phoneSurface: true,
            );
          },
        );

        testWidgets(
          'binary input is unreadable but an empty file is not in $variant',
          (
            tester,
          ) async {
            final empty = _ContactFile('empty.$extension', const []);
            final picker = _ContactPicker(empty);
            await _withField(
              tester,
              picker,
              (flow) async {
                await flow.openPicker(label: l10n.personCreateImportContacts);
                final noContacts = find.text(l10n.contactImportEmptyFile);
                final unreadable = find.text(
                  l10n.contactImportReadFailed,
                  findRichText: true,
                );
                await _revealContact(tester, noContacts);
                expect(noContacts, findsOneWidget);
                expect(unreadable, findsNothing);
                await flow.closeContactChecklist();

                // A PNG signature followed by binary bytes is not a contact file,
                // even when a file has been renamed with an allowed extension.
                picker.file = _ContactFile('binary.$extension', const [
                  0x89,
                  0x50,
                  0x4e,
                  0x47,
                  0x0d,
                  0x0a,
                  0x1a,
                  0x0a,
                  0,
                  0xff,
                ]);
                await flow.reopenContactPicker();
                expect(unreadable, findsOneWidget);
                expect(noContacts, findsNothing);
                expect(flow.batches, isEmpty);
              },
              locale: locale,
              phoneSurface: true,
            );
          },
        );

        testWidgets('a truncated $variant contact file is unreadable', (
          tester,
        ) async {
          final file = _ContactFile(
            'truncated.$extension',
            utf8.encode(
              extension == 'vcf'
                  ? 'BEGIN:VCARD\nVERSION:3.0\nFN:Anna Lane\n'
                  : 'Name,E-mail 1 - Value\n"Anna Lane,anna@example.test',
            ),
          );
          await _withField(
            tester,
            _ContactPicker(file),
            (flow) async {
              await flow.openPicker(label: l10n.personCreateImportContacts);
              expect(
                find.text(l10n.contactImportReadFailed, findRichText: true),
                findsOneWidget,
              );
              expect(find.text(l10n.contactImportEmptyFile), findsNothing);
              expect(flow.batches, isEmpty);
            },
            locale: locale,
            phoneSurface: true,
          );
        });

        testWidgets(
          'email fragments find contacts in a 1000-row $variant file',
          (
            tester,
          ) async {
            const name = 'Nora Lane';
            const email = 'support@lantern.example';
            final otherNames = List.generate(999, (index) => 'Person $index');
            final file = extension == 'vcf'
                ? _vCard([
                    for (final other in otherNames) _Card(other),
                    const _Card(name, email: email),
                  ])
                : _ContactFile(
                    'contacts.csv',
                    utf8.encode(
                      [
                        'Name,E-mail 1 - Value',
                        for (final other in otherNames) '$other,',
                        '$name,$email',
                      ].join('\n'),
                    ),
                  );
            await _withField(
              tester,
              _ContactPicker(file),
              (flow) async {
                await flow.openPicker(label: l10n.personCreateImportContacts);
                final search = _searchField(russian: language == 'ru');
                expect(
                  find.text(l10n.contactImportPreview(1000, 0, 0)),
                  findsOneWidget,
                );
                await tester.enterText(search, 'pErSoN 998');
                await _settle(tester);
                await _revealContact(tester, _contactLabel('Person 998'));
                expect(_contactLabel('Person 998'), findsOneWidget);

                await tester.enterText(search, 'LaNtErN');
                await _settle(tester);
                await _revealContact(
                  tester,
                  find.byWidgetPredicate(
                    (widget) =>
                        widget is Text &&
                        (widget.data == name ||
                            widget.data == l10n.contactImportNoMatches),
                    description:
                        'the matching contact or the no-matches message',
                  ),
                );
                expect(_contactLabel(name), findsOneWidget);
                expect(find.text(l10n.contactImportNoMatches), findsNothing);
                expect(_contactLabel('Person 998'), findsNothing);
                await _tap(tester, _contactCheck(name));
                await flow.submit(label: l10n.contactImportAction);
                expect(
                  flow.rows.single,
                  allOf(
                    containsPair('name', name),
                    containsPair('emails', [email]),
                  ),
                );
              },
              locale: locale,
              phoneSurface: true,
            );
          },
        );

        testWidgets('an already-on-map row cannot join an import in $variant', (
          tester,
        ) async {
          const existing = 'Mira Lane';
          const newcomer = 'Nora Lane';
          await _withField(
            tester,
            _ContactPicker(
              _contactExport(extension, const [
                _Card(existing),
                _Card(newcomer),
              ]),
            ),
            (
              flow,
            ) async {
              await flow.openPicker(label: l10n.personCreateImportContacts);
              await _trySelectingOnMapContact(
                tester,
                l10n,
                existing,
                other: newcomer,
              );
              await _revealContact(tester, _contactLabel(newcomer));
              await _tap(tester, _contactCheck(newcomer));
              await flow.submit(label: l10n.contactImportAction);
              expect(flow.rows.map((row) => row['name']), [newcomer]);
            },
            locale: locale,
            phoneSurface: true,
          );
        });

        testWidgets(
          'reopening a file excludes the contact just imported in $variant',
          (
            tester,
          ) async {
            const saved = 'Nora Lane';
            const newcomer = 'Anna Lane';
            var imported = false;
            await _withField(
              tester,
              _ContactPicker(
                _contactExport(extension, const [
                  _Card(saved),
                  _Card(newcomer),
                ]),
              ),
              (
                flow,
              ) async {
                await flow.openPicker(label: l10n.personCreateImportContacts);
                await _revealContact(tester, _contactLabel(saved));
                await _tap(tester, _contactCheck(saved));
                await flow.submit(label: l10n.contactImportAction);
                expect(flow.rows.single['name'], saved);
                await flow.closeContactChecklist();
                await flow.reopenContactPicker();
                await _trySelectingOnMapContact(
                  tester,
                  l10n,
                  saved,
                  other: newcomer,
                );
                await _revealContact(tester, _contactLabel(newcomer));
                await _tap(tester, _contactCheck(newcomer));
                await _tap(tester, find.text(l10n.contactImportAction));
                expect(flow.batches, hasLength(2));
                expect(
                  _submittedRows(flow.batches.last).map((row) => row['name']),
                  [newcomer],
                );
              },
              locale: locale,
              phoneSurface: true,
              respond: (call) {
                if (call.field == _batch && !imported) {
                  imported = true;
                  return _batchResult(call, created: const {saved: _createdId});
                }
                if (call.field == 'constellationField' && imported) {
                  return _fieldAfterContactImport(saved);
                }
                return null;
              },
            );
          },
        );

        testWidgets(
          'the owner panel shows private details only when kept in $variant',
          (
            tester,
          ) async {
            const name = 'Nora Lane';
            const email = 'Nora@Example.test';
            const phone = '+1 555 555 0101';
            // Return the retained values from the Field, not copies of the
            // file strings. Rendering only the local preview would fail.
            const retainedEmail = 'nora@example.test';
            const retainedPhone = '+15555550101';
            // Run the existing no-retention path first so it is exercised
            // even while rendering retained details is still unimplemented.
            for (final keep in [false, true]) {
              bool? keptDetails;
              await _withField(
                tester,
                _ContactPicker(
                  _contactExport(extension, const [
                    _Card(name, email: email, phone: phone),
                  ]),
                ),
                (flow) async {
                  await flow.openPicker(label: l10n.personCreateImportContacts);
                  expect(
                    _toggleValue(tester, l10n.contactImportKeepDetails),
                    isFalse,
                  );
                  if (keep) {
                    await _tap(tester, _toggle(l10n.contactImportKeepDetails));
                  }
                  await _revealContact(tester, _contactLabel(name));
                  await _tap(tester, _contactCheck(name));
                  await flow.submit(label: l10n.contactImportAction);
                  expect(flow.batches.single.variables['keepContacts'], keep);
                  expect(
                    flow.rows.single,
                    allOf(
                      containsPair('emails', [email]),
                      containsPair('phones', [phone]),
                    ),
                  );
                  await flow.closeContactChecklist();
                  await _tap(
                    tester,
                    find.byTooltip(l10n.buttonClose).hitTestable(),
                  );
                  final calls = flow.wire.calls;
                  expect(
                    calls.skip(calls.indexOf(flow.batches.single) + 1),
                    contains(
                      isA<AvatarWireCall>().having(
                        (call) => call.field,
                        'query field',
                        'constellationField',
                      ),
                    ),
                    reason: 'Import must refetch the Field from the server',
                  );
                  // The newly imported node can be outside the phone camera.
                  tester
                      .element(find.byType(ConstellationAppBarRow))
                      .read<ConstellationCubit>()
                      .selectPhantom(_createdId);
                  await _settle(tester);
                  final panel = find.byType(PhantomContextPanel);
                  expect(
                    find.descendant(of: panel, matching: find.text(name)),
                    findsOneWidget,
                  );
                  for (final detail
                      in keep
                          ? [retainedEmail, retainedPhone]
                          : [email, phone, retainedEmail, retainedPhone]) {
                    expect(
                      find.descendant(
                        of: panel,
                        matching: find.textContaining(
                          detail,
                          findRichText: true,
                        ),
                      ),
                      keep ? findsWidgets : findsNothing,
                    );
                  }
                },
                locale: locale,
                phoneSurface: true,
                respond: (call) {
                  if (call.field == _batch) {
                    keptDetails = call.variables['keepContacts'] == true;
                    return _batchResult(
                      call,
                      created: const {name: _createdId},
                    );
                  }
                  if (call.field == 'constellationField' &&
                      keptDetails != null) {
                    return _fieldAfterContactImport(
                      name,
                      emails: [if (keptDetails!) retainedEmail],
                      phones: [if (keptDetails!) retainedPhone],
                    );
                  }
                  return null;
                },
              );
            }
          },
        );
      }
    }
  });
}

Future<void> _revealContact(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    80,
    scrollable: find
        .descendant(
          of: find.byType(CustomScrollView),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        )
        .hitTestable(),
    maxScrolls: 8,
  );
  await _settle(tester);
}

Future<void> _trySelectingOnMapContact(
  WidgetTester tester,
  L10n l10n,
  String name, {
  required String other,
}) async {
  final mark = _mark(l10n.contactImportOnMap);
  await _revealContact(tester, mark);
  final row = _rowFor(name, mark, others: [other]);
  expect(row, findsOneWidget);
  final checkbox = _contactCheck(
    name,
    options: [
      l10n.contactImportKeepDetails,
      l10n.contactImportUsePhoto,
    ],
  );
  if (checkbox.evaluate().isNotEmpty &&
      tester.widget<Checkbox>(checkbox).onChanged != null) {
    await _tap(tester, checkbox);
  } else {
    await _tap(tester, find.descendant(of: row, matching: _contactLabel(name)));
  }
  expect(_importButton(label: l10n.contactImportAction).onPressed, isNull);
  if (checkbox.evaluate().isNotEmpty) {
    expect(tester.widget<Checkbox>(checkbox).onChanged, isNull);
  }
}

Object? _fieldAfterContactImport(
  String name, {
  List<String> emails = const [],
  List<String> phones = const [],
}) => constellationFieldWire(
  now: avatarFixtureTime,
  viewerId: avatarViewer.id,
  contacts: const {accountHolderId: 'Sam Reed'},
  phantoms: [
    constellationPhantomWire(
      accountlessId,
      'Mira Lane',
      now: avatarFixtureTime,
    ),
    {
      ...constellationPhantomWire(_createdId, name, now: avatarFixtureTime),
      'ownerId': avatarViewer.id,
      'emails': emails,
      'phones': phones,
    },
  ],
)['constellationField'];

Future<void> _withField(
  WidgetTester tester,
  _ContactPicker picker,
  Future<void> Function(_ImportFlow) scenario, {
  FutureOr<Object?> Function(AvatarWireCall)? respond,
  Map<String, Object?>? Function(AvatarWireCall)? errorFor,
  Map<String, Object?>? Function(AvatarWireCall)? uploadErrorFor,
  Locale locale = const Locale('en'),
  String existingName = '  Mira Lane  ',
  int? existingActiveCount,
  bool? phoneSurface,
}) async {
  final previousPicker = FilePickerPlatform.instance;
  FilePickerPlatform.instance = picker;
  addTearDown(() => FilePickerPlatform.instance = previousPicker);
  final wire = PrivateAvatarWire(
    accountlessDisplayName: existingName,
    contacts: const {accountHolderId: '  Sam Reed  '},
    errorFor: errorFor,
    uploadErrorFor: uploadErrorFor,
    responseFor: (call) async {
      final custom = await respond?.call(call);
      if (custom != null) return custom;
      switch (call.field) {
        case 'constellationField' when existingActiveCount != null:
          return constellationFieldWire(
            now: avatarFixtureTime,
            viewerId: avatarViewer.id,
            contacts: const {accountHolderId: '  Sam Reed  '},
            phantoms: [
              for (var index = 0; index < existingActiveCount; index++)
                {
                  ...constellationPhantomWire(
                    'PH${index.toString().padLeft(12, '0')}',
                    'Existing Person $index',
                    now: avatarFixtureTime,
                  ),
                  'ownerId': avatarViewer.id,
                },
            ],
          )['constellationField'];
        case 'personTags':
        case 'personAutoTags':
        case 'personTagMemberships':
          return <Object?>[];
        case _batch:
          final rows = _submittedRows(call);
          return _batchResult(
            call,
            created: {
              for (final (index, row) in rows.indexed)
                row['name']! as String:
                    'PH${(index + 1).toString().padLeft(12, '0')}',
            },
          );
        case _upload:
          return true;
        default:
          return null;
      }
    },
  );

  await wire.run((remote) async {
    final realtime = buildTestRealtimeSync();
    addTearDown(realtime.port.dispose);
    final fixture = ConstellationStoreFixture(
      ConstellationRepository(remote),
      accountId: avatarViewer.id,
      clock: FakeClockPort(avatarFixtureTime),
      wakeUp: FakeWakeUpPort(),
      realtime: realtime.case_,
    );
    final cubit = fixture.createCubit(viewer: avatarViewer);
    final tags = PeopleTagsCase(
      PeopleTagsRepository(remote),
      realtime.case_,
      env: const Env(),
      logger: Logger.detached('ContactImportTagsTest'),
    );
    addTearDown(tags.dispose);
    GetIt.I.pushNewScope(
      init: (scope) => scope
        ..registerSingleton<RemoteApiService>(remote)
        ..registerSingleton<RemoteRequestClient>(remote)
        ..registerSingleton<ConstellationFieldStoreCase>(fixture.store)
        ..registerSingleton<PeopleTagsCase>(tags)
        ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote)),
    );
    addTearDown(GetIt.I.popScope);
    await tags.load().timeout(const Duration(seconds: 4));
    await cubit.load().timeout(const Duration(seconds: 4));
    expect(cubit.state.loadError, isNull);
    expect(
      cubit.state.field?.phantoms.map((person) => person.id),
      existingActiveCount == null
          ? contains(accountlessId)
          : hasLength(existingActiveCount),
    );
    expect(cubit.state.field?.directContactIds, contains(accountHolderId));
    final phone = phoneSurface ?? locale.languageCode == 'ru';
    if (phone) await usePhoneSurface(tester);
    final composer = buildComposerHarnessComposer(eligible: const {});
    await pumpConstellationBody(
      tester,
      cubit,
      size: phone ? kPhoneSurface : const Size(1200, 900),
      locale: locale,
      disableAnimations: true,
      wrapBody: (body) => BlocProvider<ConstellationComposerCubit>.value(
        value: composer,
        child: Scaffold(
          body: Column(
            children: [
              ConstellationAppBarRow(
                legendExpanded: false,
                onToggleLegend: () {},
              ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
    try {
      await _settle(tester);
      await scenario(_ImportFlow(tester, picker, wire, locale));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });
}

class _ImportFlow {
  _ImportFlow(this.tester, this.picker, this.wire, this.locale);

  final WidgetTester tester;
  final _ContactPicker picker;
  final PrivateAvatarWire wire;
  final Locale locale;

  List<AvatarWireCall> get batches =>
      wire.calls.where((call) => call.field == _batch).toList();

  List<Map<String, Object?>> get rows => _submittedRows(batches.single);

  Future<void> openAddPerson() async {
    final label = lookupL10n(locale).personCreateAction;
    final item = find.descendant(
      of: find.byWidgetPredicate((widget) => widget is PopupMenuItem<Object?>),
      matching: find.text(label),
    );
    await _tap(
      tester,
      find.byKey(const Key('constellation.app_bar.create_here')),
    );
    await _tap(tester, item);
  }

  Future<void> openPicker({
    String label = _entry,
    bool fromAddPerson = false,
  }) async {
    if (!fromAddPerson) await openAddPerson();
    expect(picker.requests, isEmpty);
    final action = find.widgetWithText(TextButton, label);
    expect(
      action,
      findsOneWidget,
      reason: '+ Person offers contact-file import',
    );
    await _tap(tester, action);

    expect(picker.requests, hasLength(1));
    expect(picker.requests.single.type, FileType.custom);
    expect(picker.requests.single.extensions, unorderedEquals(['vcf', 'csv']));
    expect(
      batches,
      isEmpty,
      reason: 'The file stays on the device until Import',
    );
  }

  Future<void> openChecklist({bool fromAddPerson = false}) async {
    await openPicker(fromAddPerson: fromAddPerson);
    expect(_searchField(), findsOneWidget);
    expect(find.textContaining(_internalName), findsNothing);
    expect(find.bySemanticsLabel(_internalName), findsNothing);
  }

  Future<void> closeContactChecklist() async {
    await _tap(
      tester,
      find.byTooltip(lookupL10n(locale).buttonClose).hitTestable(),
    );
    await tester.pump(kTenturaSheetCloseTapShield);
    expect(_searchField(russian: locale.languageCode == 'ru'), findsNothing);
  }

  Future<void> reopenContactPicker() async {
    final requestsBefore = picker.requests.length;
    await _tap(
      tester,
      find.widgetWithText(
        TextButton,
        lookupL10n(locale).personCreateImportContacts,
      ),
    );
    expect(picker.requests, hasLength(requestsBefore + 1));
  }

  Future<void> tick(String name) => _tap(tester, _contactCheck(name));

  Future<void> tickByName(Iterable<String> names) async {
    final search = _searchField(russian: locale.languageCode == 'ru');
    expect(search, findsOneWidget);
    for (final name in names) {
      // Filter to the row to select it in the lazy list.
      await tester.enterText(search, name);
      await _settle(tester);
      await tick(name);
      expect(_selected(tester, name), isTrue);
    }
    await tester.enterText(search, '');
    await _settle(tester);
  }

  Future<void> submit({String label = _import, bool settle = true}) async {
    expect(_importButton(label: label).onPressed, isNotNull);
    await _tap(tester, find.text(label), settle: settle);
    if (!settle) return;
    expect(batches, hasLength(1));
    expect(batches.single.isMutation, isTrue);
    expect(batches.single.path, '/api/v2/graphql');
  }
}

Map<String, Object?>? _raisedPhantomLimit(AvatarWireCall call) =>
    call.field == 'myEffectiveLimits'
    ? {
        '__typename': 'EffectiveLimits',
        'activePhantomCap': 300,
        'contactCheckDaily': 250,
      }
    : null;

Finder _anyText(Iterable<String> values) {
  final texts = values.toSet();
  return find.byWidgetPredicate(
    (widget) => widget is Text && texts.contains(widget.data),
    description: 'Text matching one of the localized capacity messages',
  );
}

List<Map<String, Object?>> _submittedRows(AvatarWireCall call) =>
    (call.variables['rows']! as List<Object?>).cast<Map<String, Object?>>();

// As on the server, rowIndex is relative to the submitted rows. Returning
// created entries out of order catches callers that zip the two lists.
Map<String, Object?> _batchResult(
  AvatarWireCall call, {
  required Map<String, String> created,
  Map<String, String> refused = const {},
  Map<String, bool?> matchAnswers = const {},
}) {
  final indices = {
    for (final (index, row) in _submittedRows(call).indexed)
      row['name']! as String: index,
  };
  return {
    '__typename': 'PhantomImportResult',
    'created': [
      for (final entry in created.entries)
        {
          '__typename': 'PhantomImportCreated',
          'rowIndex':
              indices[entry.key] ??
              (throw StateError('No submitted contact named ${entry.key}')),
          'id': entry.value,
          if (matchAnswers.containsKey(entry.key))
            'alreadyOnTentura': matchAnswers[entry.key],
        },
    ],
    'existing': <Object?>[],
    'refused': [
      for (final entry in refused.entries)
        {
          '__typename': 'PhantomImportRefused',
          'rowIndex': indices[entry.key]!,
          'message': entry.value,
        },
    ],
  };
}

String _uploadId(AvatarWireCall call) {
  expect(call.path, '/api/v2/graphql');
  expect(call.isMutation, isTrue);
  expect(call.variables['subjectUserId'], isNull);
  expect(
    call.file,
    isNotEmpty,
    reason: 'The photo is sent in the multipart upload',
  );
  return call.variables['subjectPhantomId']! as String;
}

Uint8List _jpeg(img.ColorRgb8 color) =>
    img.encodeJpg(img.Image(width: 8, height: 8)..clear(color));

void _expectPhoto(AvatarWireCall upload, {required bool red}) {
  final pixel = img.decodeJpg(Uint8List.fromList(upload.file!))!.getPixel(0, 0);
  expect(pixel.r.compareTo(pixel.b), red ? isPositive : isNegative);
}

class _ContactPicker extends FilePickerPlatform {
  _ContactPicker(this.file);

  _ContactFile? file;
  final requests = <({FileType type, List<String>? extensions})>[];

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    requests.add((type: type, extensions: allowedExtensions));
    return [?file];
  }
}

final class _ContactFile extends PlatformFile {
  _ContactFile(this.name, List<int> content)
    : bytes = Uint8List.fromList(content);

  _ContactFile.fixture(String name)
    : this(name, File('$_fixturePath/$name').readAsBytesSync());

  @override
  final String name;
  final Uint8List bytes;

  @override
  Uri get uri => Uri.dataFromBytes(bytes);
  @override
  XFile get xFile => XFile.fromData(bytes, name: name);
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

class _Card {
  const _Card(this.name, {this.email, this.phone, this.photo});

  final String name;
  final String? email;
  final String? phone;
  final Uint8List? photo;
}

_ContactFile _names(List<String> names) => _vCard([
  for (final name in names) _Card(name),
]);

_ContactFile _contactExport(String extension, List<_Card> contacts) =>
    extension == 'vcf'
    ? _vCard(contacts)
    : _ContactFile(
        'contacts.csv',
        utf8.encode(
          [
            'Name,E-mail 1 - Value,Phone 1 - Value',
            for (final contact in contacts)
              '${contact.name},${contact.email ?? ''},${contact.phone ?? ''}',
          ].join('\n'),
        ),
      );

RegExp _contactDetailCapCopy({required bool russian}) {
  final email = russian
      ? r'(?:(?:адрес[а-яё]*\s+)?электронн[а-яё]*\s+(?:почт|адрес)[а-яё]*|почтов[а-яё]*\s+адрес[а-яё]*|почт[а-яё]*|имейл[а-яё]*|e[-‑ ]?mails?)'
      : r'\b(?:e[-‑ ]?mails?|electronic mail)(?:\s+addresses?)?\b';
  final phone = russian
      ? r'(?:номер[а-яё]*(?:\s+телефон[а-яё]*)?|телефон[а-яё]*)'
      : r'\b(?:phones?|telephones?|mobiles?)(?:\s+numbers?)?\b';
  final limit = russian
      ? r'(?:до\s+10|не\s+(?:более|больше|свыше)|максимум|максимальн|огранич|лимит|первые|только)'
      : r'\b(?:up to|at most|no more than|limit(?:s|ed)?|maximum|max|cap(?:ped)?|first|only)\b';
  final perPerson = russian
      ? r'(?:(?:на|для|у|в|по)\s+(?:(?:кажд[а-яё]*|од[а-яё]*|одн[а-яё]*|импортированн[а-яё]*)\s+)*(?:контакт[а-яё]*|человек[а-яё]*|персон[а-яё]*)|(?:кажд|один)[а-яё]*\s+(?:контакт[а-яё]*|человек[а-яё]*|персон[а-яё]*))'
      : r'\b(?:(?:per|for each|for every|for a)\s+(?:imported\s+)?(?:contact|person|individual)|(?:each|every|a|one)\s+(?:imported\s+)?(?:contact|person|individual))\b';
  final eachType = russian
      ? r'(?:кажд[а-яё]*\s+(?:вид[а-яё]*|тип[а-яё]*|категори[а-яё]*)|кажд[а-яё]*\s+из\s+них|отдельно)'
      : r'\b(?:each|per)\s+(?:detail\s+)?(?:type|kind|category)\b|\beach\b(?!\s+(?:imported\s+)?(?:contact|person|individual)\b)|\bapiece\b';
  const ten = r'\b10\b';
  String tenOf(String type) => '(?:$ten\\s+$type|$type\\s*[:=–—-]?\\s*$ten)';

  // Both quantities may be stated separately or once with an explicit "each".
  final bothQuantities =
      '(?:${tenOf(email)}.*${tenOf(phone)}|${tenOf(phone)}.*${tenOf(email)})';
  final conjunction = russian
      ? r'(?:\s+и\s+|\s*[/,]\s*)'
      : r'(?:\s+and\s+|\s*[&/,]\s*)';
  final bothTypes = '(?:$email$conjunction$phone|$phone$conjunction$email)';
  final sharedQuantity =
      '(?=.*(?:$eachType))(?:$ten\\s+(?:each of\\s+)?$bothTypes|$bothTypes\\s*[:=–—-]?\\s*$ten)';
  return RegExp(
    '^(?=.*$limit)(?=.*$perPerson).*(?:$bothQuantities|$sharedQuantity)',
    caseSensitive: false,
    dotAll: true,
  );
}

_ContactFile _sharedEmailVCard({
  Iterable<String> firstExtraEmails = const [],
  Iterable<String> lastExtraEmails = const [],
  Iterable<String> firstPhones = const [],
  Iterable<String> lastPhones = const [],
}) => _ContactFile(
  'contacts.vcf',
  utf8.encode(
    [
      'BEGIN:VCARD',
      'VERSION:3.0',
      'FN:Anna Home',
      'EMAIL:anna@example.test',
      for (final email in firstExtraEmails) 'EMAIL:$email',
      for (final phone in firstPhones) 'TEL:$phone',
      'END:VCARD',
      'BEGIN:VCARD',
      'VERSION:3.0',
      'FN:Boris Lane',
      'EMAIL:boris@example.test',
      'END:VCARD',
      'BEGIN:VCARD',
      'VERSION:4.0',
      'FN:Anna Home',
      'EMAIL:ANNA@Example.TEST',
      for (final email in lastExtraEmails) 'EMAIL:$email',
      for (final phone in lastPhones) 'TEL;VALUE=uri:tel:$phone',
      'END:VCARD',
    ].join('\r\n'),
  ),
);

_ContactFile _vCard(List<_Card> cards) => _ContactFile(
  'contacts.vcf',
  utf8.encode(
    [
      for (final card in cards) ...[
        'BEGIN:VCARD',
        'VERSION:3.0',
        'FN:${card.name}',
        if (card.email case final email?) 'EMAIL:$email',
        if (card.phone case final phone?) 'TEL:$phone',
        if (card.photo case final photo?)
          'PHOTO;ENCODING=b;TYPE=JPEG:${base64Encode(photo)}',
        'END:VCARD',
      ],
    ].join('\r\n'),
  ),
);

Finder _contactLabel(String name) => find.textContaining(
  RegExp('^\\s*${RegExp.escape(name)}\\s*\$'),
);

Finder _mark(String label) => find.textContaining(
  RegExp('^${RegExp.escape(label)}\\.?\$', caseSensitive: false),
);

Finder _contactCheck(String name, {List<String> options = _englishOptions}) =>
    _controlByLabel(_contactLabel(name), _rowChecks(options));

bool? _selected(WidgetTester tester, String name) =>
    tester.widget<Checkbox>(_contactCheck(name)).value;

// A status belongs to a contact when the smallest branch that contains both
// excludes the other contact labels. A marked row can omit its checkbox.
Finder _rowFor(String name, Finder status, {required List<String> others}) {
  final otherLabels = others
      .expand((other) => _contactLabel(other).evaluate())
      .toSet();
  final otherContacts = find.byElementPredicate(otherLabels.contains);
  final rows = <Element>{};
  for (final label in _contactLabel(name).evaluate()) {
    label.visitAncestorElements((ancestor) {
      final branch = find.byElementPredicate(
        (element) => identical(element, ancestor),
      );
      if (find
          .descendant(of: branch, matching: otherContacts)
          .evaluate()
          .isNotEmpty) {
        return false;
      }
      if (find.descendant(of: branch, matching: status).evaluate().isEmpty) {
        return true;
      }
      rows.add(ancestor);
      return false;
    });
  }
  return find.byElementPredicate(
    rows.contains,
    description: 'the $name row with $status',
  );
}

const _englishOptions = [_usePhoto, _keepDetails];

Finder _rowChecks([List<String> options = _englishOptions]) {
  final optionControls = options
      .expand((label) => _toggle(label).evaluate())
      .toSet();
  return find.byElementPredicate(
    (element) =>
        element.widget is Checkbox && !optionControls.contains(element),
    description: 'contact row checkbox',
  );
}

Finder _toggle(String label) => _controlByLabel(
  find.text(label),
  find.byWidgetPredicate((widget) => widget is Switch || widget is Checkbox),
);

bool? _toggleValue(WidgetTester tester, String label) =>
    switch (tester.widget(_toggle(label))) {
      Switch(:final value) => value,
      Checkbox(:final value) => value,
      _ => throw StateError('No toggle for $label'),
    };

// Associate the label and its control by their nearest common branch. This
// works for Material list tiles and for a row with a separate label and control.
Finder _controlByLabel(Finder label, Finder controls) {
  final matchingControls = <Element>{};
  for (final element in label.evaluate()) {
    element.visitAncestorElements((ancestor) {
      final found = find
          .descendant(
            of: find.byElementPredicate(
              (candidate) => identical(candidate, ancestor),
            ),
            matching: controls,
          )
          .evaluate()
          .toList();
      if (found.isEmpty) return true;
      if (found.length == 1) matchingControls.add(found.single);
      return false;
    });
  }
  return find.byElementPredicate(
    matchingControls.contains,
    description: 'control for $label',
  );
}

Finder _editingMark({bool russian = false}) => find.byWidgetPredicate((widget) {
  final text = switch (widget) {
    Text() => widget.data ?? widget.textSpan?.toPlainText(),
    TextField() => widget.decoration?.errorText,
    _ => null,
  };
  return text != null &&
      (russian ? _russianEditingNeeded : _editingNeeded).hasMatch(text);
}, description: 'short-name editing indication');

Iterable<String> _inputLabels(Widget widget) => switch (widget) {
  TextField() => [
    widget.decoration?.labelText,
    widget.decoration?.hintText,
  ].whereType<String>(),
  SearchBar() => [widget.hintText].whereType<String>(),
  _ => const [],
};

Finder _searchField({bool russian = false}) {
  final search = RegExp(
    russian ? 'поиск|искать|найти' : 'search',
    caseSensitive: false,
  );
  return find.byWidgetPredicate(
    (widget) => _inputLabels(widget).any(search.hasMatch),
    description: 'contact search field',
  );
}

ButtonStyleButton _importButton({String label = _import}) =>
    find
            .ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate(
                (widget) => widget is ButtonStyleButton,
              ),
            )
            .evaluate()
            .single
            .widget
        as ButtonStyleButton;

Future<void> _editName(
  WidgetTester tester,
  String current,
  String name, {
  String Function()? editTooltip,
  VoidCallback? afterOpen,
}) async {
  final field = find.byWidgetPredicate(
    (widget) => widget is EditableText && widget.controller.text == current,
    description: '$current name editor',
  );
  if (field.evaluate().isEmpty) {
    await _tap(tester, find.byTooltip(editTooltip?.call() ?? 'Edit name'));
    afterOpen?.call();
  }
  expect(field, findsOneWidget);
  await tester.ensureVisible(field);
  await tester.enterText(field, name);
  await _settle(tester);
}

Future<void> _tap(
  WidgetTester tester,
  Finder finder, {
  bool settle = true,
}) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  if (settle) await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 4),
  );
  expect(tester.takeException(), isNull);
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done,
  String event,
) async {
  for (var i = 0; i < 20 && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue, reason: 'Expected $event');
}

final _copyLetters = RegExp('[A-Za-zА-Яа-яЁё]');
final _cyrillic = RegExp('[А-Яа-яЁё]');
final _productAndFormats = RegExp(
  r'^(?:Tentura|CSV|VCF|vCard)(?:[ /,]+(?:Tentura|CSV|VCF|vCard))*$',
);

String _normalizeCopy(String text) =>
    text.replaceAll(RegExp(r'\s+'), ' ').trim();

Set<String> _displayedCopy() {
  final copy = <String>{};
  void add(String? text) {
    if (text != null && _copyLetters.hasMatch(text)) {
      copy.add(_normalizeCopy(text));
    }
  }

  for (final element
      in find
          .byWidgetPredicate(
            (widget) =>
                widget is RichText ||
                widget is Tooltip ||
                widget is TextField ||
                widget is SearchBar ||
                widget is Semantics,
          )
          .evaluate()) {
    switch (element.widget) {
      case final RichText text:
        add(text.text.toPlainText(includeSemanticsLabels: false));
      case final Tooltip tooltip:
        add(tooltip.message ?? tooltip.richMessage?.toPlainText());
      case final TextField field:
        add(field.decoration?.labelText);
        add(field.decoration?.hintText);
        add(field.decoration?.helperText);
        add(field.decoration?.errorText);
      case final SearchBar search:
        add(search.hintText);
      case final Semantics semantics:
        add(semantics.properties.label);
        add(semantics.properties.hint);
        add(semantics.properties.tooltip);
    }
  }
  return copy;
}

Map<String, Object?> _catalog(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, Object?>;

class _ImportCopy {
  _ImportCopy(this.language);

  final String language;
  final _english = _catalog('en');
  final _russian = _catalog('ru');
  final _checked = <String, bool>{};

  Iterable<String> get _keys =>
      _english.keys.where((key) => !key.startsWith('@'));

  String label(String english) {
    final localized = _labelsFor(english);
    expect(
      localized,
      hasLength(1),
      reason: 'A shared key translates "$english"',
    );
    return localized.single;
  }

  Set<String> _labelsFor(String expected) {
    final localized = <String>{};
    for (final key in _keys) {
      final en = _english[key];
      final ru = _russian[key];
      if (en is String &&
          en.toLowerCase() == expected.toLowerCase() &&
          ru is String &&
          _publicRussian(ru)) {
        localized.add(language == 'ru' ? ru : en);
      }
    }
    return localized;
  }

  void expectLocalized(
    Set<String> displayed, {
    required String stage,
    required Set<String> fixtureValues,
  }) {
    final missing = displayed.where(
      (text) => !_checked.putIfAbsent(
        text,
        () =>
            !_internalName.hasMatch(text) &&
            (language != 'ru' || _publicRussian(text)) &&
            _hasTranslation(text, fixtureValues),
      ),
    );
    expect(
      missing,
      isEmpty,
      reason:
          '$language $stage copy must come from matching en and ru ARB entries',
    );
  }

  bool _hasTranslation(String shown, Set<String> fixtureValues) {
    final strings = language == 'ru' ? _russian : _english;
    for (final key in _keys) {
      final en = _english[key];
      final ru = _russian[key];
      if (en is! String ||
          ru is! String ||
          en.trim().isEmpty ||
          _internalName.hasMatch(en) ||
          !_publicRussian(ru)) {
        continue;
      }
      final template = strings[key]! as String;
      if (_normalizeCopy(template) == shown) return true;
      final argumentStart = template.indexOf('{');
      if (argumentStart < 0 ||
          !shown.startsWith(
            _normalizeCopy(template.substring(0, argumentStart)),
          )) {
        continue;
      }
      final metadata = _english['@$key'] as Map<String, dynamic>?;
      final placeholders = metadata?['placeholders'] as Map<String, dynamic>?;
      if (placeholders == null || placeholders.isEmpty) continue;
      final numbers = <int>{
        0,
        1,
        2,
        3,
        32,
        200,
        for (final match in RegExp(r'\d+').allMatches(shown))
          int.parse(match[0]!),
      };
      final format = MessageFormat(template, locale: language);
      for (final args in _messageArguments(
        placeholders.entries.toList(),
        numbers,
        fixtureValues,
      )) {
        if (_normalizeCopy(format.format(args)) == shown) {
          final counterpart = language == 'ru'
              ? MessageFormat(en).format(args)
              : MessageFormat(ru, locale: 'ru').format(args);
          if (language == 'ru'
              ? counterpart.trim().isNotEmpty &&
                    !_internalName.hasMatch(counterpart)
              : _publicRussian(counterpart)) {
            return true;
          }
        }
      }
    }
    return false;
  }
}

bool _publicRussian(String text) =>
    !_internalName.hasMatch(text) &&
    (_cyrillic.hasMatch(text) || _productAndFormats.hasMatch(text));

// Render actual ICU messages using the values this fixture can display. An
// arbitrary wildcard could incorrectly match a hardcoded untranslated label.
Iterable<Map<String, Object>> _messageArguments(
  List<MapEntry<String, dynamic>> placeholders,
  Set<int> numbers,
  Set<String> fixtureValues,
) sync* {
  if (placeholders.isEmpty) {
    yield {};
    return;
  }
  final placeholder = placeholders.first;
  final type = (placeholder.value as Map<String, dynamic>)['type'];
  final values = switch (type) {
    'int' || 'num' || 'double' => numbers,
    'String' => fixtureValues,
    null || 'Object' => <Object>{...numbers, ...fixtureValues},
    _ => const <Object>[],
  };
  for (final rest in _messageArguments(
    placeholders.sublist(1),
    numbers,
    fixtureValues,
  )) {
    for (final value in values) {
      yield {placeholder.key: value, ...rest};
    }
  }
}
