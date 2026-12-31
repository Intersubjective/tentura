@TestOn('vm')
@Tags(['add-person-lifecycle'])
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:tentura/app/sentry/sentry_init.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../../integration_test/support/add_person_sheet_controls.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phantom_capacity_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/open_add_person.dart';

const _name = 'Anna';
const _personToRemove = 'PH000000000000';
const _launchLabel = 'Open add-person sheet';

void main() {
  testWidgets(
    'A prefilled name survives a confirmed refusal and reports only the successful ID',
    (tester) async {
      final owner = _OwnerPeople(activeCount: 0, rejectFirstCreate: true);
      final ids = <String>[];
      await _withOpenSheet(
        tester,
        owner,
        'en',
        (copy) async {
          await _tapSave(tester, copy);
          _expectRefusedCreate(tester, owner, copy);
          expect(
            find.text(copy.errorGenericAction, findRichText: true),
            findsOneWidget,
          );
          expect(ids, isEmpty);

          await _retrySave(tester, owner, copy);
          expect(ids, [owner.activePeople.keys.single]);
        },
        initialName: _name,
        onPersonCreated: (id) async => ids.add(id),
      );
    },
  );

  for (final locale in ['en', 'ru']) {
    testWidgets(
      'single-person capacity refusal shows local copy without a Sentry issue ($locale)',
      (tester) async {
        final owner = _OwnerPeople(activeCount: privatePersonLimit);
        final transport = _RecordingTransport();
        final options = SentryFlutterOptions();
        configureSentryOptions(options);
        options
          ..dsn = 'https://public@example.invalid/1'
          ..transport = transport
          ..tracesSampleRate = 0
          ..enableLogs = false;
        await tester.runAsync(() async {
          // Pass the same Flutter options configured by the app without
          // installing Flutter integrations in the test binding.
          // ignore: invalid_use_of_internal_member
          await Sentry.init((_) {}, options: options);
        });
        addTearDown(Sentry.close);

        await _withOpenSheet(tester, owner, locale, (copy) async {
          const control = 'Unexpected error after single-person save';
          await tester.runAsync(() async {
            await _tapSave(tester, copy);
            await Sentry.captureException(StateError(control));
          });
          _expectRefusedCreate(tester, owner, copy);
          expectFullCapacityMessage(
            tester,
            find.text(copy.contactImportCapReached, findRichText: true),
          );
          expect(
            transport.events.map((event) => event.throwable.toString()),
            orderedEquals([contains(control)]),
            reason: 'Only the unexpected control error should reach Sentry',
          );
        });
      },
    );

    testWidgets(
      'a full map shows the capacity message and preserves the name ($locale)',
      (tester) async {
        final owner = _OwnerPeople(activeCount: privatePersonLimit);
        await _withOpenSheet(tester, owner, locale, (copy) async {
          await _tapSave(tester, copy);

          _expectRefusedCreate(tester, owner, copy);
          expect(owner.activePeople, hasLength(privatePersonLimit));
          expectFullCapacityMessage(
            tester,
            find.text(privatePersonLimitMessage(locale), findRichText: true),
          );
        });
      },
    );
  }

  testWidgets(
    'Save creates one person after the owner frees a slot in another session',
    (tester) async {
      final owner = _OwnerPeople(activeCount: privatePersonLimit);
      await _withOpenSheet(tester, owner, 'en', (copy) async {
        await _tapSave(tester, copy);
        _expectRefusedCreate(tester, owner, copy);

        await owner.removeFromAnotherSession();
        expect(owner.activePeople, hasLength(privatePersonLimit - 1));
        expect(find.text(copy.personCreateTitle), findsOneWidget);

        await _retrySave(tester, owner, copy);
        expect(owner.activePeople, hasLength(privatePersonLimit));
      });
    },
  );

  testWidgets(
    'Save can retry a confirmed create rejection without duplicating the person',
    (tester) async {
      final owner = _OwnerPeople(activeCount: 0, rejectFirstCreate: true);
      await _withOpenSheet(tester, owner, 'en', (copy) async {
        await _tapSave(tester, copy);
        _expectRefusedCreate(tester, owner, copy);

        await _retrySave(tester, owner, copy);
        expect(owner.activePeople.values, [_name]);
      });
    },
  );
}

Finder _nameField(L10n copy) => find.byWidgetPredicate(
  (widget) =>
      widget is TextField &&
      widget.decoration?.labelText == copy.personCreateName,
);

Finder _save(L10n copy) => addPersonAction(copy.localeName);

Future<void> _settle(WidgetTester tester) => tester.pumpAndSettle(
  const Duration(milliseconds: 40),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 3),
);

Future<void> _tapSave(WidgetTester tester, L10n copy) async {
  final save = _save(copy);
  expect(save, findsOneWidget);
  expect(
    tester.widget<FilledButton>(save).onPressed,
    isNotNull,
    reason: 'The add action is enabled once the request has finished',
  );
  await tester.ensureVisible(save);
  await _settle(tester);
  await tester.tap(save.hitTestable());
  await _settle(tester);
}

void _expectRefusedCreate(WidgetTester tester, _OwnerPeople owner, L10n copy) {
  expect(tester.takeException(), isNull);
  expect(owner.requestedNames, [_name]);
  expect(owner.activePeople.values, isNot(contains(_name)));
  expect(find.text(copy.personCreateTitle), findsOneWidget);
  expect(
    tester
        .widget<EditableText>(
          find.descendant(
            of: _nameField(copy),
            matching: find.byType(EditableText),
          ),
        )
        .controller
        .text,
    _name,
  );
}

Future<void> _retrySave(
  WidgetTester tester,
  _OwnerPeople owner,
  L10n copy,
) async {
  await _tapSave(tester, copy);

  expect(tester.takeException(), isNull);
  expect(owner.requestedNames, [_name, _name]);
  expect(
    owner.activePeople.values.where((name) => name == _name),
    hasLength(1),
  );
  expect(
    owner.sent.map((call) => call.operationName),
    isNot(contains('PhantomInviteEnsure')),
  );
  expect(find.text(copy.personCreateTitle), findsNothing);
  expect(personAddedHeading(copy.localeName, _name), findsOneWidget);
  expect(skipPersonInvite(copy.localeName), findsOneWidget);
}

Future<void> _withOpenSheet(
  WidgetTester tester,
  _OwnerPeople owner,
  String locale,
  Future<void> Function(L10n copy) exercise, {
  String? initialName,
  Future<void> Function(String)? onPersonCreated,
}) async {
  final open = bindAddPerson(
    initialName: initialName ?? omittedInitialName,
    onPersonCreated: onPersonCreated,
    position: const ConstellationAnchorPosition(
      xUnits: 1,
      yUnits: 1,
      coordinateSpaceVersion: 1,
    ),
    onImportContacts: (_) async {},
  );
  await usePhoneSurface(tester);
  await withRemoteWire(
    {},
    owner.sent,
    (remote) async {
      final services = GetIt.I..pushNewScope();
      addTearDown(services.popScope);
      services
        ..registerSingleton<Logger>(Logger.detached('CreatePersonRecovery'))
        ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote));

      try {
        await tester.pumpPeopleTagsWidget(
          MaterialApp(
            locale: Locale(locale),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => unawaited(
                    open(context),
                  ),
                  child: const Text(_launchLabel),
                ),
              ),
            ),
          ),
        );
        final launcher = find.text(_launchLabel);
        final copy = L10n.of(tester.element(launcher))!;
        await tester.tap(launcher);
        await _settle(tester);
        if (initialName == null) {
          final name = _nameField(copy);
          await tester.ensureVisible(name);
          await tester.enterText(name, _name);
          await _settle(tester);
        }
        await exercise(copy);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    errorFor: owner.errorFor,
    responseFor: owner.respond,
  );
}

final class _OwnerPeople {
  _OwnerPeople({required int activeCount, this.rejectFirstCreate = false})
    : activePeople = {
        for (var index = 0; index < activeCount; index++)
          'PH${index.toString().padLeft(12, '0')}': 'Person $index',
      };

  final sent = <WireSent>[];
  final Map<String, String> activePeople;
  final bool rejectFirstCreate;

  Iterable<Object?> get requestedNames => sent
      .where((call) => call.operationName == 'PhantomCreate')
      .map((call) => call.variables['name']);

  Map<String, dynamic>? errorFor(WireSent call) {
    if (call.operationName != 'PhantomCreate') return null;
    if (activePeople.length >= privatePersonLimit) {
      return privatePersonLimitError();
    }
    if (rejectFirstCreate && requestedNames.length == 1) {
      return wireCodeError(1005);
    }
    return null;
  }

  Future<Map<String, dynamic>> respond(WireSent call) async {
    switch (call.operationName) {
      case 'PhantomCreate':
        final id =
            'PH${(privatePersonLimit + requestedNames.length).toString().padLeft(12, '0')}';
        activePeople[id] = call.variables['name']! as String;
        return {'phantomCreate': id};
      case 'PhantomDelete':
        return {
          'phantomDelete': activePeople.remove(call.variables['id']) != null,
        };
      default:
        throw StateError('Unexpected GraphQL operation ${call.operationName}');
    }
  }

  Future<void> removeFromAnotherSession() => withRemoteWire(
    {},
    <WireSent>[],
    (remote) => PhantomRepository(remote).delete(id: _personToRemove),
    responseFor: respond,
  );
}

final class _RecordingTransport implements Transport {
  final events = <SentryEvent>[];

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    for (final item in envelope.items) {
      if (item.originalObject case final SentryEvent event) {
        events.add(event);
      }
    }
    return envelope.header.eventId;
  }
}
