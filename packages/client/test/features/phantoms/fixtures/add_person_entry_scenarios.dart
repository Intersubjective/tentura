import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/contact_import_limits.dart';

import '../../../support/constellation_field_wire_fixture.dart';
import '../../../support/constellation_store_fixture.dart';
import '../../../support/people_tags_widget_harness.dart';
import '../../../support/phone_surface.dart';
import '../../../support/remote_wire_harness.dart';
import '../../../support/vcard_contact_picker.dart';

const _accountId = 'Uviewer000001';
const _createdId = 'PH0123456789ab';
const _friend = 'Sam Reed';
const _placeholder = 'Mira Lane';
const _newName = 'Анна';
const _open = 'Open add-person from this page';

typedef NonMapAddPerson =
    Future<void> Function(
      BuildContext, {
      required String accountId,
      required Iterable<String> Function() friendNames,
      String? initialName,
      Future<void> Function(String)? onPersonCreated,
    });

void addPersonEntryScenarios(NonMapAddPerson open) {
  testWidgets(
    'a plain page saves a prefilled person without a pin and refreshes the Field once',
    (
      tester,
    ) async {
      final ids = <String>[];
      await _withHost(
        tester,
        open,
        initialName: _newName,
        onPersonCreated: (id) async => ids.add(id),
        (sent, copy) async {
          final reads = _fieldReads(sent);
          expect(reads, greaterThan(0));
          expect(
            PhantomFieldAccess.enabled!.field!.phantoms.map((p) => p.id),
            isNot(contains(_createdId)),
          );
          await _tap(tester, find.text(_open));
          expect(find.byType(FriendsScreen), findsNothing);
          expect(_name(tester, copy), _newName);
          expect(_fieldReads(sent), reads);
          final save = find.widgetWithText(
            FilledButton,
            copy.personCreateAddToMap,
          );
          expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
          await _tap(tester, save);
          expect(
            find.text(copy.personAddedToMapHeading(_newName)),
            findsOneWidget,
          );
          final creates = sent.where(
            (call) => call.operationName == 'PhantomCreate',
          );
          expect(creates.single.variables['name'], _newName);
          expect(creates.single.variables['position'], isNull);
          expect(ids, [_createdId]);
          expect(_fieldReads(sent), reads + 1);
          expect(
            PhantomFieldAccess.enabled!.field!.phantoms.map((p) => p.id),
            contains(_createdId),
          );
          await _tap(tester, find.text(copy.personCreateNotNow));
          expect(find.text(_open).hitTestable(), findsOneWidget);
          expect(_fieldReads(sent), reads + 1);
          expect(ids, [_createdId]);
        },
      );
    },
  );

  testWidgets(
    'a plain page opens import with existing people marked and only private people counted',
    (
      tester,
    ) async {
      const newContact = 'Nora Vale';
      final picker = FilePickerPlatform.instance;
      FilePickerPlatform.instance = VCardContactPicker([
        _friend,
        _placeholder,
        newContact,
      ]);
      addTearDown(() => FilePickerPlatform.instance = picker);
      // The host can omit both initialName and onPersonCreated.
      await _withHost(tester, open, (sent, copy) async {
        await _tap(tester, find.text(_open));
        expect(_name(tester, copy), isEmpty);
        await _tap(
          tester,
          find.widgetWithText(TextButton, copy.personCreateImportContacts),
        );
        expect(find.byType(FriendsScreen), findsNothing);
        expect(
          find.text(copy.contactImportCapacity(kMaxActivePhantomsPerOwner - 1)),
          findsOneWidget,
        );
        final search = _field(copy.contactImportSearch);
        final contactList = find
            .descendant(
              of: find.byType(CustomScrollView).hitTestable(),
              matching: find.byType(Scrollable),
            )
            .first;
        for (final (name, onMap) in [
          (_friend, true),
          (_placeholder, true),
          (newContact, false),
        ]) {
          await tester.enterText(search, name);
          await tester.pumpAndSettle();
          final checkbox = find.byWidgetPredicate(
            (w) => w is Checkbox && w.semanticLabel == name,
          );
          // Checklist rows are built lazily; reveal each search result.
          await tester.scrollUntilVisible(
            checkbox,
            60,
            scrollable: contactList,
          );
          await tester.pumpAndSettle();
          expect(checkbox, findsOneWidget, reason: name);
          final row = find
              .ancestor(of: checkbox, matching: find.byType(Row))
              .first;
          expect(row, findsOneWidget, reason: name);
          expect(
            find.descendant(
              of: row,
              matching: find.text(copy.contactImportOnMap),
            ),
            onMap ? findsOneWidget : findsNothing,
          );
          final control = tester.widget<Checkbox>(checkbox);
          expect(control.value, isFalse);
          expect(control.onChanged, onMap ? isNull : isNotNull);
        }
        expect(
          sent.map((call) => call.operationName),
          isNot(contains('PhantomCreate')),
        );
      });
    },
  );
}

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

String _name(WidgetTester tester, L10n copy) => tester
    .widget<EditableText>(
      find.descendant(
        of: _field(copy.personCreateName),
        matching: find.byType(EditableText),
      ),
    )
    .controller
    .text;

int _fieldReads(List<WireSent> sent) => sent
    .where((call) => call.operationName == 'ConstellationFieldFetch')
    .length;

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _withHost(
  WidgetTester tester,
  NonMapAddPerson open,
  Future<void> Function(List<WireSent>, L10n) scenario, {
  String? initialName,
  Future<void> Function(String)? onPersonCreated,
}) async {
  await usePhoneSurface(tester);
  SharedPreferences.setMockInitialValues({});
  final sent = <WireSent>[];
  final now = DateTime.utc(2026, 11, 24);
  final people = {'PH000000000001': _placeholder};
  await withRemoteWire(
    {},
    sent,
    (remote) async {
      final field = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: _accountId,
        now: () => now,
      );
      final services = GetIt.I..pushNewScope();
      addTearDown(services.popScope);
      services
        ..registerSingleton<Logger>(Logger.detached('PlainAddPersonHost'))
        ..registerSingleton<ConstellationFieldStoreCase>(field.store)
        ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote));
      final access = PhantomFieldAccess.enabled!;
      final lease = access.lease()..setVisible(true);
      try {
        await access.load();
        await tester.pumpPeopleTagsWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            locale: const Locale('en'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => unawaited(
                    initialName == null && onPersonCreated == null
                        ? open(
                            context,
                            accountId: _accountId,
                            friendNames: () => [_friend],
                          )
                        : open(
                            context,
                            accountId: _accountId,
                            friendNames: () => [_friend],
                            initialName: initialName,
                            onPersonCreated: onPersonCreated,
                          ),
                  ),
                  child: const Text(_open),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(FriendsScreen, skipOffstage: false), findsNothing);
        await scenario(sent, lookupL10n(const Locale('en')));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        lease.dispose();
      }
    },
    responseFor: (call) async {
      switch (call.operationName) {
        case 'PhantomCreate':
          people[_createdId] = call.variables['name']! as String;
          return {'phantomCreate': _createdId};
        case 'ConstellationFieldFetch':
        case 'ConstellationAnchorsFetch':
          return constellationFieldWire(
            now: now,
            viewerId: _accountId,
            phantoms: [
              for (final person in people.entries)
                constellationPhantomWire(person.key, person.value, now: now),
            ],
          );
        case 'MyEffectiveLimits':
          return {
            'myEffectiveLimits': {
              '__typename': 'EffectiveLimits',
              'activePhantomCap': kMaxActivePhantomsPerOwner,
              'contactCheckDaily': 200,
            },
          };
        default:
          throw StateError('Unexpected operation ${call.operationName}');
      }
    },
  );
}
