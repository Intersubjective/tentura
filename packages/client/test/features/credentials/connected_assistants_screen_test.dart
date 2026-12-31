@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/credentials/domain/entity/agent_grant.dart';
import 'package:tentura/features/credentials/ui/screen/credentials_screen.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/relative_time.dart';

import '../../support/expansion_panel_expectations.dart';
import '../../support/expansion_tile_outline.dart';
import 'connected_assistants_test_support.dart';

const _assistant = 'Claude';
const _longName = 'Ассистент для совместной работы и обсуждений организации';
const _ru = Locale('ru');
const _english = Locale('en');
const _scopeList = [retainedScope, removableScope];

void main() {
  accessWidgetTest(
    'revoked assistant access expansion panel draws 16 px frames and reveals the name',
    (tester, app) async {
      const name = 'Нина';
      await _openList(tester, app, [
        assistantGrant(name: name, revoked: true),
      ], locale: _ru);
      expect(app.server.reads, greaterThan(0));

      final title = lookupL10n(_ru).assistantGrantRevoked;
      final fold = find.widgetWithText(ExpansionTile, title);
      final header = find.descendant(of: fold, matching: find.text(title));
      expect(find.text(name), findsNothing);
      final divider = tester.element(fold).tt.divider;
      final collapsed = paintedExpansionFrame(tester, fold, header);

      await tapAccessControl(tester, header);
      final assistant = find.descendant(of: fold, matching: find.text(name));
      expect(assistant.hitTestable(), findsOneWidget);
      final expanded = paintedExpansionFrame(tester, fold, header);

      final frame = insetDividerFrame(divider);
      expect([collapsed, expanded], orderedEquals([frame, frame]));
    },
  );

  group('Assistant connection actions', () {
    for (final locale in assistantDiscoveryLocales) {
      final language = locale.languageCode;
      accessWidgetTest(
        'Copy writes the connector URL and confirms success on a $language phone',
        (tester, app) async {
          final writes = _recordClipboard(tester);
          await _openList(tester, app, [], locale: locale);
          expectDiscoveryPhone(tester, find.byType(CredentialsScreen));
          final empty = _assistantEmptyState(locale);
          final l10n = lookupL10n(locale);
          final button = _connectorCopyButton(empty, l10n);
          final messages = <String>[];
          final effects = GetIt.I<UiEffectPort>().effects.listen((effect) {
            if (effect is ShowMessage) {
              messages.add(effect.message.toL10n(l10n.localeName));
            }
          });
          addTearDown(effects.cancel);
          expect(writes, isEmpty);

          await tapVisibleDiscoveryControl(tester, button);

          expect(writes, [serverAbsoluteUri('/mcp').toString()]);
          final confirmation = l10n.beaconRoomCopiedToClipboard;
          expect(messages, [confirmation]);
          expect(_copyConfirmation(confirmation), findsOneWidget);
        },
      );

      accessWidgetTest(
        'the guide opens the configured public URL on a $language phone',
        (tester, app) async {
          final launcher = _RecordingPlatformRepository();
          await _openList(
            tester,
            app,
            [],
            locale: locale,
            platformRepository: launcher,
          );
          expect(GetIt.I<PlatformRepositoryPort>(), same(launcher));
          expectDiscoveryPhone(tester, find.byType(CredentialsScreen));
          final empty = _assistantEmptyState(locale);
          final initialRoutes = app.router.stackData
              .map((r) => r.name)
              .toList();
          expect(launcher.urls, isEmpty);

          await tapVisibleDiscoveryControl(
            tester,
            _in(
              empty,
              find.text(AssistantDiscoveryMessage.guide.localized(locale)),
            ),
          );

          // Deliberately configured to a different host from the connector.
          // The landing-page config key is supplied by the test environment.
          const configured = String.fromEnvironment(
            'ASSISTANT_CONNECTION_HELP_URL',
          );
          expect(Uri.tryParse(configured)?.scheme, 'https');
          expect(launcher.urls, [Uri.parse(configured)]);
          expect(app.router.stackData.map((r) => r.name), initialRoutes);
          expect(find.byType(CredentialsScreen), findsOneWidget);
        },
      );
    }

    accessWidgetTest('a rejected clipboard write never confirms success', (
      tester,
      app,
    ) async {
      final writes = _recordClipboard(tester, reject: true);
      await _openList(tester, app, []);
      await tapVisibleDiscoveryControl(
        tester,
        _connectorCopyButton(
          _assistantEmptyState(_english),
          lookupL10n(_english),
        ),
      );

      expect(writes, [serverAbsoluteUri('/mcp').toString()]);
      expect(
        _copyConfirmation(lookupL10n(_english).beaconRoomCopiedToClipboard),
        findsNothing,
      );
      expect(find.byType(CredentialsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  accessWidgetTest(
    'Revoked fold frames former assistants without moving visible content',
    (
      tester,
      app,
    ) async {
      const previous = 'Previous assistant';
      await _openList(tester, app, [
        assistantGrant(),
        assistantGrant(
          id: '60e1679e-4e15-4f82-aab6-c720109efabf',
          name: previous,
          revoked: true,
        ),
      ]);
      expect(app.server.reads, greaterThan(0));
      final heading = find.text(lookupL10n(_english).assistantGrantRevoked);
      final fold = find.widgetWithText(
        ExpansionTile,
        lookupL10n(_english).assistantGrantRevoked,
      );
      final active = _tile(_assistant);
      final revoked = _tile(previous);
      await tester.ensureVisible(heading);
      await settleAccessScreen(tester);
      expect(heading.hitTestable(), findsOneWidget);
      expect(active.hitTestable(), findsOneWidget);
      expect(revoked, findsNothing);

      ({Offset heading, Offset active, double scrollOffset}) visibleContent() =>
          (
            heading: tester.getTopLeft(heading),
            active: tester.getTopLeft(active),
            scrollOffset: Scrollable.of(
              tester.element(heading),
            ).position.pixels,
          );

      final before = visibleContent();
      expect(
        before.scrollOffset,
        greaterThan(0),
        reason: 'exercise a scrolled list',
      );
      final collapsed = paintedExpansionOutline(tester, fold).shape;
      await tapAccessControl(tester, heading);
      expect(revoked, findsOneWidget);
      final expanded = paintedExpansionOutline(tester, fold);
      final revokedBounds = tester.getRect(revoked);
      expect(revokedBounds.intersect(expanded.bounds), revokedBounds);
      expect(
        visibleContent(),
        before,
        reason: 'opening must not move existing content',
      );

      await tapAccessControl(tester, heading);
      expect(revoked, findsNothing);
      expect(
        visibleContent(),
        before,
        reason: 'closing must restore the same view',
      );
      final outline = insetExpansionOutline(Theme.of(tester.element(heading)));
      expect(
        (collapsed: collapsed, expanded: expanded.shape),
        (collapsed: outline, expanded: outline),
      );
    },
  );

  // The spec requires a localized live count but does not quote its copy.
  // Pin the proposed singular and plural strings, not just a number or stem.
  for (final (locale, activeCopy, revokedCopy) in const [
    (_english, '3 live pre-approvals', '1 live pre-approval'),
    (
      _ru,
      '3 действующих предварительных одобрения',
      '1 действующее предварительное одобрение',
    ),
  ]) {
    accessWidgetTest(
      'active and revoked assistant tiles show their own live pre-approval counts (${locale.languageCode})',
      (tester, app) async {
        const previous = 'Previous assistant';
        await _openList(tester, app, [
          assistantGrant(preapprovalCount: 3),
          assistantGrant(
            id: '60e1679e-4e15-4f82-aab6-c720109efabf',
            name: previous,
            revoked: true,
            preapprovalCount: 1,
          ),
        ], locale: locale);
        expect(app.server.reads, greaterThan(0));
        await tapAccessControl(
          tester,
          find.text(lookupL10n(locale).assistantGrantRevoked),
        );
        for (final (name, copy) in [
          (_assistant, activeCopy),
          (previous, revokedCopy),
        ]) {
          final tile = _tile(name);
          expect(tile, findsOneWidget);
          expect(
            find.descendant(
              of: tile,
              matching: find.text(copy, findRichText: true),
            ),
            findsOneWidget,
            reason: '$name should show its own live count in localized copy',
          );
        }
      },
    );
  }

  accessWidgetTest('switching off a scope sends only the remaining scope', (
    tester,
    app,
  ) async {
    await _openGrant(tester, app);

    final control = _discussionSwitch();
    expect(tester.widget<Switch>(control).value, isTrue);
    await tapAccessControl(tester, control);

    expect(app.server.updates, [
      _update(scopes: [retainedScope]),
    ]);
  });

  accessWidgetTest(
    'a removed scope stays visible and cannot be granted again',
    (
      tester,
      app,
    ) async {
      await _openGrant(tester, app);

      final control = _discussionSwitch();
      expect(tester.widget<Switch>(control).onChanged, isNotNull);
      await tapAccessControl(tester, control);

      expect(app.server.updates, [
        _update(scopes: [retainedScope]),
      ]);
      final removed = tester.widget<Switch>(control);
      expect(removed.value, isFalse);
      expect(removed.onChanged, isNull);
      await tester.tap(control, warnIfMissed: false);
      await settleAccessScreen(tester);
      expect(tester.widget<Switch>(control).value, isFalse);
      expect(app.server.updates, hasLength(1));
    },
  );

  accessWidgetTest(
    'confirming revocation moves the active grant into collapsed history',
    (
      tester,
      app,
    ) async {
      await _openGrant(tester, app);
      final revoke = _copy(r'^Revoke( access)?$');
      final dialog = find.byType(TenturaConfirmDialog);

      await tapAccessControl(tester, revoke);
      expect(dialog, findsOneWidget);
      expect(app.server.revocations, isEmpty);
      await tapAccessControl(
        tester,
        find.descendant(
          of: dialog,
          matching: find.text(lookupL10n(_english).buttonCancel),
        ),
      );
      expect(app.server.revocations, isEmpty);

      await tapAccessControl(tester, revoke);
      final readsBeforeRevoke = app.server.reads;
      final prompt = tester.widget<TenturaConfirmDialog>(dialog);
      await tapAccessControl(
        tester,
        find.descendant(
          of: dialog,
          matching: find.text(
            prompt.confirmLabel ??
                MaterialLocalizations.of(tester.element(dialog)).okButtonLabel,
          ),
        ),
      );

      expect(app.server.revocations, [grantId]);
      expect(app.server.reads, greaterThan(readsBeforeRevoke));
      expect(dialog, findsNothing);
      expect(accessSectionHeading('Connected assistants'), findsOneWidget);
      expect(_tile(_assistant), findsNothing);

      final history = accessSectionHeading('Revoked');
      await tapAccessControl(tester, history);
      final revokedTile = _tile(_assistant);
      expect(revokedTile, findsOneWidget);
      expect(
        tester.getTopLeft(revokedTile).dy,
        greaterThan(tester.getTopLeft(history).dy),
      );
      await tapAccessControl(tester, history);
      expect(revokedTile, findsNothing);
    },
  );

  accessWidgetTest(
    'an unverified assistant is labelled Unverified in its tile',
    (
      tester,
      app,
    ) async {
      await _openList(tester, app, [assistantGrant(verified: false)]);

      final tile = _tile(_assistant);
      expect(tile, findsOneWidget);
      expect(_in(tile, _copy(r'\bunverified\b')), findsWidgets);
      expect(_in(tile, _copy(r'\bverified\b')), findsNothing);
    },
  );

  accessWidgetTest('Russian grant list and detail fit a 375 × 667 screen', (
    tester,
    app,
  ) async {
    await _openList(
      tester,
      app,
      [assistantGrant(name: _longName)],
      locale: _ru,
    );

    expect(accessSectionHeading('Подключённые ассистенты'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tapAccessControl(tester, _tile(_longName));
    expect(find.byType(Switch), findsWidgets);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  accessWidgetTest('confirmation can change to none and back to the default', (
    tester,
    app,
  ) async {
    await _openGrant(tester, app);

    await tapAccessControl(tester, _copy(r'^Confirm nothing$'));
    expect(app.server.updates, [_update(confirmMode: 'none')]);

    await tapAccessControl(
      tester,
      _copy(r'^Confirm negative actions( \(default\))?$'),
    );
    expect(app.server.updates, [
      _update(confirmMode: 'none'),
      _update(revision: 1),
    ]);
  });

  accessWidgetTest('revoked grants appear only in collapsed history', (
    tester,
    app,
  ) async {
    const oldClient = 'Previous assistant';
    await _openList(tester, app, [
      assistantGrant(),
      assistantGrant(
        id: '60e1679e-4e15-4f82-aab6-c720109efabf',
        name: oldClient,
        revoked: true,
      ),
    ]);

    expect(_tile(_assistant), findsOneWidget);
    expect(find.text(oldClient), findsNothing);
    final history = find.text('Revoked');
    await tapAccessControl(tester, history);
    expect(_tile(oldClient), findsOneWidget);
    expect(_tile(_assistant), findsOneWidget);
    expect(
      tester.getTopLeft(_tile(oldClient)).dy,
      greaterThan(tester.getTopLeft(history).dy),
    );
    await tapAccessControl(tester, history);
    expect(find.text(oldClient), findsNothing);
    expect(_tile(_assistant), findsOneWidget);
  });

  accessWidgetTest(
    'an empty assistant list explains how to connect to the server',
    (
      tester,
      app,
    ) async {
      await _openList(tester, app, []);
      expect(app.server.reads, greaterThan(0));
      final section = find.byWidgetPredicate(
        (widget) =>
            widget is TenturaMenuGroup &&
            widget.title == 'Connected assistants',
        description: 'the Connected assistants menu group',
      );
      expect(section, findsOneWidget);
      expect(
        _in(
          section,
          find.textContaining(
            serverAbsoluteUri('/mcp').toString(),
            findRichText: true,
          ),
        ),
        findsWidgets,
      );
      expect(_in(section, _copy(r'\bconnect\b')), findsWidgets);
      expect(_in(section, find.byType(TenturaMenuTile)), findsNothing);
    },
  );

  accessWidgetTest(
    'refresh shows an assistant returned by the account API',
    (
      tester,
      app,
    ) async {
      await _openList(tester, app, []);
      final readsBeforeRefresh = app.server.reads;
      expect(readsBeforeRefresh, greaterThan(0));
      const addedClient = 'Assistant registered after opening Settings';
      expect(_tile(addedClient), findsNothing);

      app.server.addGrant(assistantGrant(name: addedClient, verified: false));
      await tester.drag(find.byType(ListView), const Offset(0, 360));
      await settleAccessScreen(tester);

      expect(app.server.reads, greaterThan(readsBeforeRefresh));
      final fetched = _tile(addedClient);
      expect(fetched, findsOneWidget);
      expect(_in(fetched, _copy(r'\bunverified\b')), findsWidgets);
    },
  );

  accessWidgetTest(
    'a verified assistant tile shows its name and last-used time',
    (
      tester,
      app,
    ) async {
      final now = DateTime.now();
      final lastUsed = now.subtract(const Duration(hours: 2, minutes: 5));
      await _openList(tester, app, [assistantGrant(lastUsed: lastUsed)]);

      final tile = _tile(_assistant);
      expect(tile, findsOneWidget);
      expect(_in(tile, _copy(r'\bverified\b')), findsWidgets);
      expect(_in(tile, _copy(r'\bunverified\b')), findsNothing);
      final relative = compactRelativeTimeAgo(
        when: lastUsed,
        now: now,
        l10n: lookupL10n(_english),
      );
      expect(
        _in(tile, find.textContaining(relative, findRichText: true)),
        findsWidgets,
      );
    },
  );

  accessWidgetTest(
    'a confirmation edit sends the version read from the grant list',
    (
      tester,
      app,
    ) async {
      await _openList(tester, app, [assistantGrant()], locale: _ru);
      await tapAccessControl(tester, _tile(_assistant));
      final l10n = lookupL10n(_ru);
      expect(_selectedConfirmation(tester), AgentConfirmMode.negativeOnly);

      await tapAccessControl(tester, find.text(l10n.assistantGrantConfirmAll));

      expect(app.server.updates, [_update(confirmMode: 'all_outward')]);
      expect(_selectedConfirmation(tester), AgentConfirmMode.allOutward);
      expect(tester.takeException(), isNull);
    },
  );

  accessWidgetTest(
    'successive edits in one sheet use the new version and display both changes',
    (
      tester,
      app,
    ) async {
      await _openGrant(tester, app);
      final l10n = lookupL10n(_english);
      await tapAccessControl(tester, find.text(l10n.assistantGrantConfirmAll));
      final firstEditShowedError = find.byType(SnackBar).evaluate().isNotEmpty;
      await _saveBudget(tester, '50');

      expect(app.server.updates, [
        _update(confirmMode: 'all_outward'),
        _update(confirmMode: 'all_outward', budget: 50, revision: 1),
      ]);
      expect(_selectedConfirmation(tester), AgentConfirmMode.allOutward);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '50',
      );
      expect(firstEditShowedError, isFalse);
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  group('Unsaved daily budget', () {
    accessWidgetTest(
      'stays in the same field after changing confirmation on a Russian phone',
      (tester, app) async {
        final originalController = await _draftBudgetAndChangeConfirmation(
          tester,
          app,
        );

        final controller = _budgetController(tester);
        expect(controller.text, '50');
        expect(controller, same(originalController));
      },
    );

    accessWidgetTest(
      'can be saved after a confirmation change without retyping',
      (tester, app) async {
        await _draftBudgetAndChangeConfirmation(tester, app);

        await tapAccessControl(tester, find.text(lookupL10n(_ru).buttonSave));

        expect(app.server.updates, [
          _update(confirmMode: 'all_outward'),
          _update(confirmMode: 'all_outward', budget: 50, revision: 1),
        ]);
        _expectGrantReload(app, revision: 2);
        expect(_selectedConfirmation(tester), AgentConfirmMode.allOutward);
        expect(_budgetController(tester).text, '50');
      },
    );

    accessWidgetTest('stays in the field after changing admission', (
      tester,
      app,
    ) async {
      await _openGrant(tester, app);
      final admission = find.byType(DropdownButton<AgentAdmissionMode>);
      expect(
        tester.widget<DropdownButton<AgentAdmissionMode>>(admission).value,
        AgentAdmissionMode.any,
      );
      await _draftBudget(tester);

      await tapAccessControl(tester, admission);
      await tapAccessControl(
        tester,
        find
            .text(lookupL10n(_english).assistantGrantAdmissionKnown)
            .hitTestable(),
      );

      expect(app.server.updates, [_update(admissionMode: 'known_only')]);
      _expectGrantReload(app, revision: 1);
      expect(
        tester.widget<DropdownButton<AgentAdmissionMode>>(admission).value,
        AgentAdmissionMode.knownOnly,
      );
      expect(_budgetController(tester).text, '50');
    });

    accessWidgetTest('stays in the field after disabling Discussions read', (
      tester,
      app,
    ) async {
      await _openGrant(tester, app);
      final permission = _discussionSwitch();
      expect(tester.widget<Switch>(permission).value, isTrue);
      await _draftBudget(tester);

      await tapAccessControl(tester, permission);

      expect(app.server.updates, [
        _update(scopes: [retainedScope]),
      ]);
      _expectGrantReload(app, revision: 1);
      expect(tester.widget<Switch>(permission).value, isFalse);
      expect(_budgetController(tester).text, '50');
    });
  });

  accessWidgetTest(
    'a stale edit shows an error and reloads the other tab’s policy in the open sheet',
    (
      tester,
      app,
    ) async {
      await _openGrant(tester, app);
      final l10n = lookupL10n(_english);
      final readsBeforeEdit = app.server.reads;
      expect(_selectedConfirmation(tester), AgentConfirmMode.negativeOnly);
      app.server.editPolicyInAnotherTab(grantId, {
        'confirmMode': 'none',
        'dailyOutwardBudget': 75,
      });

      await tapAccessControl(tester, find.text(l10n.assistantGrantConfirmAll));

      expect(find.byType(SnackBar), findsOneWidget);
      expect(app.server.reads, greaterThan(readsBeforeEdit));
      expect(app.server.updates, [_update(confirmMode: 'all_outward')]);
      expect(_selectedConfirmation(tester), AgentConfirmMode.none);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '75',
      );
    },
  );

  accessWidgetTest(
    'editing each policy setting preserves the other grant settings',
    (
      tester,
      app,
    ) async {
      await _openGrant(tester, app);

      await tapAccessControl(tester, _copy(r'^Confirm all visible actions$'));
      expect(app.server.updates, [_update(confirmMode: 'all_outward')]);

      final knownPeople = _copy(r'^Known people only$');
      if (knownPeople.hitTestable().evaluate().isEmpty) {
        await tapAccessControl(tester, _copy(r'^(Any|Anyone|Any person)$'));
      }
      await tapAccessControl(tester, knownPeople.hitTestable());
      expect(app.server.updates, [
        _update(confirmMode: 'all_outward'),
        _update(
          confirmMode: 'all_outward',
          admissionMode: 'known_only',
          revision: 1,
        ),
      ]);

      await _saveBudget(tester, '5');
      expect(app.server.updates, [
        _update(confirmMode: 'all_outward'),
        _update(
          confirmMode: 'all_outward',
          admissionMode: 'known_only',
          revision: 1,
        ),
        _update(
          confirmMode: 'all_outward',
          admissionMode: 'known_only',
          budget: 5,
          revision: 2,
        ),
      ]);
    },
  );
}

Future<void> _openList(
  WidgetTester tester,
  AccessApp app,
  List<Map<String, Object?>> grants, {
  Locale locale = _english,
  PlatformRepositoryPort? platformRepository,
}) async {
  await app.start(
    locale: locale,
    grants: grants,
    platformRepository: platformRepository,
  );
  expect(find.byType(CredentialsScreen), findsOneWidget);
  expect(
    accessSectionHeading(lookupL10n(locale).signInMethodsYours),
    findsOneWidget,
  );
  expect(find.textContaining(credentialEmailAddress), findsOneWidget);
}

Future<void> _openGrant(
  WidgetTester tester,
  AccessApp app, {
  Locale locale = _english,
}) async {
  await _openList(tester, app, [assistantGrant()], locale: locale);
  await tapAccessControl(tester, _tile(_assistant));
  expect(app.server.reads, greaterThan(0));
}

Future<TextEditingController> _draftBudgetAndChangeConfirmation(
  WidgetTester tester,
  AccessApp app,
) async {
  await _openGrant(tester, app, locale: _ru);
  expect(_selectedConfirmation(tester), AgentConfirmMode.negativeOnly);
  final controller = await _draftBudget(tester);

  await tapAccessControl(
    tester,
    find.text(lookupL10n(_ru).assistantGrantConfirmAll),
  );

  expect(app.server.updates, [_update(confirmMode: 'all_outward')]);
  _expectGrantReload(app, revision: 1);
  expect(_selectedConfirmation(tester), AgentConfirmMode.allOutward);
  return controller;
}

Future<TextEditingController> _draftBudget(WidgetTester tester) async {
  final budget = find.byType(TextField);
  final controller = _budgetController(tester);
  expect(controller.text, '9');
  await tester.ensureVisible(budget);
  await tester.pump();
  await tester.enterText(budget, '50');
  await tester.pump();
  expect(_budgetController(tester).text, '50');
  return controller;
}

TextEditingController _budgetController(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!;

void _expectGrantReload(AccessApp app, {required int revision}) {
  expect(app.server.lastReadVersions, [grantVersions[revision]]);
  expect(find.byType(SnackBar), findsNothing);
}

AgentConfirmMode? _selectedConfirmation(WidgetTester tester) => tester
    .widget<RadioGroup<AgentConfirmMode>>(
      find.byType(RadioGroup<AgentConfirmMode>),
    )
    .groupValue;

Future<void> _saveBudget(WidgetTester tester, String value) async {
  final budget = find.byType(TextField);
  expect(budget, findsOneWidget);
  await tester.ensureVisible(budget);
  await tester.enterText(budget, value);
  final save = _copy(r'^(Save|Apply)$').hitTestable();
  if (save.evaluate().isNotEmpty) {
    await tapAccessControl(tester, save);
  } else {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleAccessScreen(tester);
  }
}

Finder _copy(String pattern) => find.textContaining(
  RegExp(pattern, caseSensitive: false),
  findRichText: true,
);

Finder _tile(String name) => find.widgetWithText(TenturaMenuTile, name);

Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder _discussionSwitch() => _in(
  find.ancestor(
    of: _copy(r'\bdiscussions?\b'),
    matching: find.byWidgetPredicate(
      (widget) => widget is TenturaMenuTile || widget is ListTile,
    ),
  ),
  find.byType(Switch),
);

Map<String, Object?> _update({
  List<String> scopes = _scopeList,
  String confirmMode = 'negative_only',
  String admissionMode = 'any',
  int budget = 9,
  int revision = 0,
}) => {
  'id': grantId,
  'version': grantVersions[revision],
  'scopes': unorderedEquals(scopes),
  'policy': {
    'confirmMode': confirmMode,
    'admissionMode': admissionMode,
    'dailyOutwardBudget': budget,
  },
};

Finder _assistantEmptyState(Locale locale) {
  final empty = find.widgetWithText(
    TenturaEmptyState,
    lookupL10n(locale).assistantGrantEmpty,
  );
  expect(
    empty,
    findsOneWidget,
    reason: 'the server returned zero assistant grants',
  );
  return empty;
}

Finder _connectorCopyButton(Finder empty, L10n l10n) {
  final label = _in(empty, find.text(l10n.copyToClipboard, findRichText: true));
  expect(
    label,
    findsOneWidget,
    reason: 'the empty state offers to copy the connector URL',
  );
  // Reuse the empty state's built-in action or an existing DS action.
  return find.ancestor(
    of: label,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is TenturaCommandButton ||
          widget is TenturaTextAction ||
          (widget is FilledButton && widget.key == TenturaEmptyState.actionKey),
    ),
  );
}

Finder _copyConfirmation(String label) => _in(
  find.byType(SnackBar),
  find.text(label, findRichText: true),
);

List<Object?> _recordClipboard(WidgetTester tester, {bool reject = false}) {
  final writes = <Object?>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      writes.add((call.arguments as Map<Object?, Object?>)['text']);
      if (reject) throw PlatformException(code: 'clipboard-not-allowed');
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return writes;
}

final class _RecordingPlatformRepository extends Fake
    implements PlatformRepositoryPort {
  final urls = <Uri>[];

  @override
  Future<String> getAppVersion() async => '1.0.0';

  @override
  Future<void> launchUri(Uri uri) async => urls.add(uri);

  @override
  Future<void> launchUserLink(Uri uri) async => urls.add(uri);
}
