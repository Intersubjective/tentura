@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/constellation_drag_cluster.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_search_layout.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura/features/constellation/domain/constellation_tag_filter.dart';
import 'package:tentura/features/constellation/domain/port/constellation_account_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/util/constellation_tap_resolver.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_composer_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_create_entry.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_no_contacts.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_geometry.dart';

import '../../../integration_test/support/add_person_sheet_controls.dart';
import '../../../integration_test/support/constellation_search_test_helpers.dart';
import '../../support/add_person_ownership.dart';
import '../../support/constellation_composer_screen_harness.dart';
import '../../support/constellation_field_wire_fixture.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/field_toolbar_checks.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/keyboard_focus.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/web_default_shortcuts.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';
import '../../support/typography_expectations.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Viewer');
const _newPerson = 'PH0123456789ab';
const _code = 'I123456789abc';
const _canvasAction = 'Add someone not on Tentura yet';
const _personAction = 'Add person';
const _ruPersonAction = 'Добавить человека';
const _ruInvitePlaceholders = 'Пригласить тех, кто ещё не здесь';
final _enInvitePlaceholders = RegExp(
  r"^Invite (?:those|people) (?:who (?:aren['’]t|are not) here yet|not on Tentura yet)$",
);
const _ruPeople = ['Анна', 'Иван', 'Ольга', 'Павел'];
const _personalLine =
    'Hi Anna, I put you on my map in Tentura — join so we can ask each other for a hand.';
const _editedLine = 'Anna, come join our neighbourhood group!';
const _appBarAdd = Key('constellation.app_bar.create_here');
const _requestItem = Key('constellation.canvas.create_menu.request');
const _postItem = Key('constellation.canvas.create_menu.post');
const _shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
final _now = DateTime.utc(2026, 11, 24, 12);
// Five sheets, with two taps to open each, one to focus the name,
// one to select its tag and one to add the person.
const _addFivePeopleTapBudget = 25;

Finder get _canvas => find.byType(GraphView<NodeDetails, EdgeDetails>);
Finder get _banner => find.byKey(ConstellationNoContactsBanner.bannerKey);
Finder _inBanner(Finder child) => find.descendant(of: _banner, matching: child);
Finder get _personInBanner => _inBanner(find.text('Add person'));
Finder _personInMenu([String label = _personAction]) => find.descendant(
  of: find.byWidgetPredicate((widget) => widget is PopupMenuItem<Object?>),
  matching: find.text(label),
);
Finder _editableNamed(Pattern label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) =>
        widget is TextField &&
        label.allMatches(widget.decoration?.labelText ?? '').isNotEmpty,
  ),
  matching: find.byType(EditableText),
);

Finder get _name => _editableNamed(RegExp(r'\bname\b', caseSensitive: false));
Finder get _message => _editableNamed(
  RegExp(r'\b(invite|invitation|message)\b', caseSensitive: false),
);

void main() {
  setUpAll(loadBundledBodyFont);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Field creation', () {
    for (final mode in ConstellationViewMode.values) {
      for (final enabled in [false, true]) {
        testWidgets(
          'the ${mode.name} toolbar menu honors the people gate (enabled: $enabled)',
          (tester) async {
            await _withField(
              tester,
              (_) async {
                await _openAppBarMenu(tester);
                expect(fieldCreationMenuLabels(tester), [
                  'New request',
                  'New post',
                  if (enabled) 'Add person',
                ]);
              },
              initialView: mode,
              enabled: enabled,
            );
          },
        );
      }

      for (final (label, kind, route) in [
        ('New request', BeaconKind.request, 'createBeacon'),
        ('New post', BeaconKind.post, 'createPost'),
        ('Add person', null, null),
      ]) {
        testWidgets(
          'the ${mode.name} menu traverses by Arrow and Tab, restores focus on Escape, and Enter starts only $label',
          (tester) async {
            await _withField(
              tester,
              (field) async {
                final nav = registerFakeAppNavigator();
                final l10n = lookupL10n(field.locale);
                final opener = find.byKey(_appBarAdd);
                const labels = ['New request', 'New post', 'Add person'];
                Future<void> open() async {
                  await _tabToControl(tester, opener);
                  await _key(tester, LogicalKeyboardKey.enter);
                  expect(fieldCreationMenuLabels(tester), labels);
                }

                void focused(String name) {
                  expect(
                    labelHasPrimaryFocus(find.text(name).hitTestable()),
                    isTrue,
                    reason: 'Keyboard focus must be on $name',
                  );
                }

                Future<void> focusFirstAction() async {
                  if (!labelHasPrimaryFocus(find.text(labels.first))) {
                    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
                    await tester.pumpAndSettle();
                  }
                  focused(labels.first);
                }

                await open();
                await focusFirstAction();
                for (final name in labels.skip(1)) {
                  await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
                  await tester.pumpAndSettle();
                  focused(name);
                }
                for (final name in labels.reversed.skip(1)) {
                  await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
                  await tester.pumpAndSettle();
                  focused(name);
                }
                for (final shift in [false, true]) {
                  for (var i = 1; i <= labels.length; i++) {
                    await _key(tester, LogicalKeyboardKey.tab, shift: shift);
                    focused(labels[(shift ? -i : i) % labels.length]);
                  }
                }
                await _key(tester, LogicalKeyboardKey.escape);
                expect(fieldCreationMenuLabels(tester), isEmpty);
                expect(ownsPrimaryFocus(opener), isTrue);
                expect(nav.intents, isEmpty);
                expect(field.composer.createCubit, isNull);
                expect(_name, findsNothing);

                await open();
                await focusFirstAction();
                for (final name in labels.skip(1).take(labels.indexOf(label))) {
                  await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
                  await tester.pumpAndSettle();
                  focused(name);
                }
                focused(label);
                expect(nav.intents, isEmpty);
                expect(field.composer.createCubit, isNull);
                expect(_name, findsNothing);
                await _key(tester, LogicalKeyboardKey.enter);
                expect(fieldCreationMenuLabels(tester), isEmpty);
                if (kind == null) {
                  expect(
                    find.text(l10n.personCreateTitle).hitTestable(),
                    findsOneWidget,
                  );
                  expect(_name, findsOneWidget);
                  expect(nav.intents, isEmpty);
                  expect(field.composer.createCubit, isNull);
                } else if (mode == ConstellationViewMode.overview) {
                  expect(nav.intents, [NavIntent(route!)]);
                  expect(field.composer.createCubit, isNull);
                  expect(_name, findsNothing);
                } else {
                  final sheet = find.byType(ConstellationComposerSheet);
                  expect(sheet, findsOneWidget);
                  expect(field.composer.createCubit, isNotNull);
                  expect(field.composer.kind, kind);
                  expect(nav.intents, isEmpty);
                  expect(_name, findsNothing);

                  // The explicit second step remains keyboard reachable.
                  final create = find
                      .descendant(
                        of: sheet,
                        matching: find.text(l10n.constellationComposerCreate),
                      )
                      .hitTestable();
                  await _tabToControl(tester, create, label: true);
                  await _key(tester, LogicalKeyboardKey.enter);
                  expect(nav.intents.map((intent) => intent.method), [route]);
                }
                expect(tester.takeException(), isNull);
              },
              initialView: mode,
              webKeyboard: true,
              homeRail: true,
            );
          },
        );
      }
    }

    for (final mode in ConstellationViewMode.values) {
      testWidgets(
        'Escape returns focus to the ${mode == ConstellationViewMode.map ? 'Graph' : 'Overview'} plus after a mouse click',
        (tester) async {
          await _withField(
            tester,
            (field) async {
              final search = fieldButton('search');
              final plus = find.byKey(_appBarAdd).hitTestable();
              await _tabToControl(tester, search);
              expect(ownsPrimaryFocus(plus), isFalse);

              await tester.tap(plus, kind: PointerDeviceKind.mouse);
              await tester.pumpAndSettle();
              expect(fieldCreationMenuLabels(tester), [
                'New request',
                'New post',
                'Add person',
              ]);
              final request = find.text('New request').hitTestable();
              if (!labelHasPrimaryFocus(request)) {
                await _key(tester, LogicalKeyboardKey.arrowDown);
              }
              expect(labelHasPrimaryFocus(request), isTrue);
              await _key(tester, LogicalKeyboardKey.arrowDown);
              expect(labelHasPrimaryFocus(find.text('New post')), isTrue);

              await _key(tester, LogicalKeyboardKey.escape);
              expect(fieldCreationMenuLabels(tester), isEmpty);
              expect(
                ownsPrimaryFocus(plus),
                isTrue,
                reason:
                    'Escape must focus the plus, not the previously focused search',
              );
              await _key(tester, LogicalKeyboardKey.enter);
              expect(fieldCreationMenuLabels(tester), [
                'New request',
                'New post',
                'Add person',
              ]);
              expect(field.mutations, isEmpty);
              expect(field.cubit.state.viewMode, mode);
            },
            initialView: mode,
            webKeyboard: true,
            homeRail: true,
          );
        },
      );
    }

    testWidgets('cold Overview adds Anna once without writing an invitation', (
      tester,
    ) async {
      await _withField(tester, (field) async {
        expect(field.cubit.graphController.viewportSize, isNull);
        expect(field.cubit.state.viewMode, ConstellationViewMode.overview);
        await _openAppBarMenu(tester);
        await _choosePerson(tester, _personInMenu());
        _expectSheet();
        expect(_entered(tester, _name), isEmpty);
        expect(field.mutations, isEmpty);
        await _enterName(tester, 'Anna');
        await _addThenSkip(tester, 'en', 'Anna');
        expect(_name, findsNothing);
        expect(
          find.text(lookupL10n(field.locale).personCreateTitle),
          findsNothing,
        );
        expect(field.mutations, ['PhantomCreate']);
        expect(field.creates.single.variables['name'], 'Anna');
        expect(field.cubit.state.viewMode, ConstellationViewMode.overview);
        expect(field.cubit.state.isComposing, isFalse);
        expect(tester.takeException(), isNull);
      }, initialView: ConstellationViewMode.overview);
    });

    testWidgets(
      'dismissing the Graph menu or person sheet preserves its panned and zoomed session',
      (tester) async {
        await _withField(tester, (field) async {
          final cubit = field.cubit;
          final graph = cubit.graphController;
          final originalScale = graph.cameraScale;
          final originalCentre = _cameraCentre(field)!;
          graph.zoomOut(0.8);
          if (graph.cameraScale == originalScale) graph.zoomIn(1.25);
          // Pan away from the initial frame without emptying the safe rect,
          // which independently triggers the map's settle-back animation.
          graph.jumpToPosition(originalCentre + const Offset(45, 70));
          await tester.pumpAndSettle();
          expect(
            cubit.fieldAnyNodeBodyInSafeRectForTest(
              insets: cubit.fieldCameraViewportSnapshotForTest,
            ),
            isTrue,
          );
          final scale = graph.cameraScale;
          final translation = graph.sceneToViewportLocal(Offset.zero);
          final centre = _cameraCentre(field);
          expect(scale, isNot(originalScale));
          expect(centre, isNot(originalCentre));
          void unchanged() {
            expect(
              tester.element(_canvas).read<ConstellationCubit>(),
              same(cubit),
            );
            expect(cubit.state.viewMode, ConstellationViewMode.map);
            expect(graph.cameraScale, scale);
            expect(graph.sceneToViewportLocal(Offset.zero), translation);
            expect(_cameraCentre(field), centre);
            expect(field.mutations, isEmpty);
          }

          await _openAppBarMenu(tester);
          expect(fieldCreationMenuLabels(tester), [
            'New request',
            'New post',
            'Add person',
          ]);
          await _dismissOverlay(tester);
          unchanged();
          await _openAppBarMenu(tester);
          await _choosePerson(tester, _personInMenu());
          _expectSheet();
          await _dismissOverlay(tester);
          expect(_name, findsNothing);
          unchanged();
          expect(tester.takeException(), isNull);
        });
      },
    );
  });

  testWidgets(
    'Field person panel takes and traps focus, then Escape returns it to the marker',
    (
      tester,
    ) async {
      await _withField(
        tester,
        (field) async {
          final l10n = lookupL10n(field.locale);
          final marker = find.bySemanticsIdentifier(
            'constellation.mapNode:${FieldPhantomNode.graphIdFor(_newPerson)}',
          );
          expect(marker, findsOneWidget);
          await _tabToControl(tester, marker);
          final opener = FocusManager.instance.primaryFocus;
          await _key(tester, LogicalKeyboardKey.enter);
          final panel = find.byType(PhantomContextPanel);
          expect(
            _inPrivatePanel(find.text('Анна')).hitTestable(),
            findsOneWidget,
          );
          final focusedOnOpen = ownsPrimaryFocus(panel);

          // Exercise Escape with no intervening Tab, then reopen for both laps.
          await _key(tester, LogicalKeyboardKey.escape);
          expect(panel, findsNothing);
          expect(FocusManager.instance.primaryFocus, same(opener));
          await _key(tester, LogicalKeyboardKey.enter);
          expect(panel, findsOneWidget);

          await _expectPersonPanelTraversal(tester, panel, l10n);
          expect(
            focusedOnOpen,
            isTrue,
            reason: 'Opening takes focus from the marker',
          );
          await _key(tester, LogicalKeyboardKey.escape);
          expect(panel, findsNothing);
          expect(FocusManager.instance.primaryFocus, same(opener));
          expect(tester.takeException(), isNull);
        },
        withPlaceholder: true,
        webKeyboard: true,
      );
    },
  );

  testWidgets(
    'Field person removal confirmation traps focus and Escape keeps the person',
    (tester) async {
      await _withField(
        tester,
        (field) async {
          final l10n = lookupL10n(field.locale);
          final marker = find.bySemanticsIdentifier(
            'constellation.mapNode:${FieldPhantomNode.graphIdFor(_newPerson)}',
          );
          await _tabToControl(tester, marker);
          await _key(tester, LogicalKeyboardKey.enter);
          final remove = _inPrivatePanel(find.text(l10n.personPanelRemove));
          await _tabToControl(tester, remove, label: true);
          final opener = FocusManager.instance.primaryFocus;
          await _key(tester, LogicalKeyboardKey.enter);

          final title = find.text(l10n.personPanelRemoveTitle);
          final dialog = find.ancestor(
            of: title,
            matching: find.byType(Dialog),
          );
          Finder action(String label) => find.descendant(
            of: dialog,
            matching: find.text(label),
          );
          final cancel = action(l10n.buttonCancel);
          final confirm = action(l10n.buttonRemove);
          expect(title.hitTestable(), findsOneWidget);
          expect(find.text(l10n.personPanelRemoveBody('Анна')), findsOneWidget);
          expect(cancel.hitTestable(), findsOneWidget);
          expect(confirm.hitTestable(), findsOneWidget);
          int? focusedAction() {
            final onCancel = labelHasPrimaryFocus(cancel);
            final onConfirm = labelHasPrimaryFocus(confirm);
            return onCancel == onConfirm ? null : (onCancel ? 0 : 1);
          }

          Future<void> escapeWithoutRemoving() async {
            await _key(tester, LogicalKeyboardKey.escape);
            expect(title, findsNothing, reason: 'Escape cancels map removal');
            expect(FocusManager.instance.primaryFocus, same(opener));
            expect(
              _inPrivatePanel(find.text('Анна')).hitTestable(),
              findsOneWidget,
            );
            expect(marker, findsOneWidget);
            expect(
              field.sent.where((call) => call.operationName == 'PhantomDelete'),
              isEmpty,
            );
          }

          final initial = focusedAction();
          await escapeWithoutRemoving();
          expect(
            initial,
            isNotNull,
            reason: 'Opening focuses a confirmation action',
          );
          await _key(tester, LogicalKeyboardKey.enter);
          expect(title.hitTestable(), findsOneWidget);
          final first = focusedAction();
          expect(first, isNotNull);
          for (final shift in [false, true]) {
            await _key(tester, LogicalKeyboardKey.tab, shift: shift);
            expect(
              focusedAction(),
              1 - first!,
              reason: 'Focus moves to the other action',
            );
            await _key(tester, LogicalKeyboardKey.tab, shift: shift);
            expect(
              focusedAction(),
              first,
              reason: 'Focus wraps without leaving the dialog',
            );
          }
          await escapeWithoutRemoving();
        },
        withPlaceholder: true,
        webKeyboard: true,
      );
    },
  );

  testWidgets(
    'Editable person dialog cycles through its actions and restores its opener after Escape',
    (tester) async {
      await _withField(
        tester,
        (field) async {
          final l10n = lookupL10n(field.locale);
          GetIt.I.registerSingleton<ConstellationFieldStoreCase>(field.store);
          const opener = Key('open-editable-person');
          await tester.pumpWidget(
            MaterialApp(
              locale: field.locale,
              theme: TenturaTheme.light(),
              shortcuts: webDefaultShortcuts,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Scaffold(
                body: Builder(
                  builder: (context) => Column(
                    children: [
                      TextButton(
                        key: opener,
                        onPressed: () => unawaited(
                          showPhantomContextSheet(
                            context,
                            id: _newPerson,
                            displayName: 'Анна',
                          ),
                        ),
                        child: const Text('Open person'),
                      ),
                      TextButton(
                        onPressed: () {},
                        child: const Text('Other action'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final trigger = find.byKey(opener);
          await _tabToControl(tester, trigger);
          final owner = FocusManager.instance.primaryFocus;
          await _key(tester, LogicalKeyboardKey.enter);
          final panel = find.byType(PhantomContextPanel);
          expect(find.byType(Dialog), findsOneWidget);
          expect(
            _inPrivatePanel(find.text('Анна')).hitTestable(),
            findsOneWidget,
          );
          final focusedOnOpen = ownsPrimaryFocus(panel);
          await _key(tester, LogicalKeyboardKey.escape);
          expect(panel, findsNothing);
          expect(FocusManager.instance.primaryFocus, same(owner));
          await _key(tester, LogicalKeyboardKey.enter);
          await _expectPersonPanelTraversal(tester, panel, l10n);
          expect(
            focusedOnOpen,
            isTrue,
            reason: 'Opening focuses the person dialog',
          );
          await _key(tester, LogicalKeyboardKey.escape);
          expect(panel, findsNothing);
          expect(FocusManager.instance.primaryFocus, same(owner));
        },
        withPlaceholder: true,
        webKeyboard: true,
      );
    },
  );

  group('Field empty-state actions for adding and inviting people', () {
    for (final (language, title, action) in [
      ('ru', 'В «Поле» пока никого нет', 'Добавить человека'),
      ('en', 'No one is on your Field yet', 'Add person'),
    ]) {
      testWidgets(
        'a map with nobody on it offers only Add person in $language',
        (
          tester,
        ) async {
          final locale = Locale(language);
          await _withField(tester, (field) async {
            final nav = _recordNavigation();
            expect(_inBanner(find.text(title)), findsOneWidget);
            expect(field.cubit.state.field!.phantoms, isEmpty);

            field.cubit.enterTagView(
              filter: const ConstellationTagFilter(
                selectedOwn: {'Tneighbours'},
              ),
              ownTagIdsOf: (_) => const {},
            );
            await tester.pumpAndSettle();
            expect(field.cubit.state.tagView, isNotNull);
            expect(_banner.hitTestable(), findsNothing);
            field.cubit.exitTagView();
            await tester.pumpAndSettle();

            final add = _inBanner(find.text(action));
            expect(_inBanner(_enabledButtons), findsOneWidget);
            expect(add.hitTestable(), findsOneWidget);
            await tester.tap(add);
            await tester.pumpAndSettle();
            expect(
              find.text(lookupL10n(locale).personCreateTitle),
              findsOneWidget,
            );
            expect(nav.calls, isEmpty);
          }, locale: locale);
        },
      );
    }

    for (final (language, title, addLabel, inviteLabel, storedInviteLabel) in [
      (
        'ru',
        'В «Поле» пока нет контактов с аккаунтами',
        'Добавить человека',
        _ruInvitePlaceholders,
        'Пригласить того, кому доверяете',
      ),
      (
        'en',
        'No contacts with accounts on your Field yet',
        'Add person',
        _enInvitePlaceholders,
        'Invite someone you trust',
      ),
    ]) {
      testWidgets(
        'a map with only a saved person offers invites first in $language',
        (
          tester,
        ) async {
          final locale = Locale(language);
          // Both account-peer cases are checked through the same map used below.
          for (final hasPlaceholder in [false, true]) {
            await _withField(
              tester,
              (field) async {
                expect(
                  field.cubit.state.field!.peers.map((peer) => peer.id),
                  contains('Ufriend000001'),
                );
                expect(_banner, findsNothing);
                await tester.pumpWidget(const SizedBox.shrink());
              },
              locale: locale,
              contacts: const {'Ufriend000001': 'Alex'},
              withPlaceholder: hasPlaceholder,
            );
          }
          await _withField(
            tester,
            (field) async {
              final nav = _recordNavigation();
              final l10n = lookupL10n(locale);
              expect(field.cubit.state.field!.phantoms, hasLength(1));
              expect(_inBanner(find.text(title)), findsOneWidget);
              expect(_inBanner(find.text(storedInviteLabel)), findsNothing);
              final invite = _inBanner(find.textContaining(inviteLabel));
              final add = _inBanner(find.text(addLabel));
              final buttons = _inBanner(_enabledButtons);
              expect(buttons, findsNWidgets(2));
              expect(
                find.descendant(
                  of: buttons.first,
                  matching: find.textContaining(inviteLabel),
                ),
                findsOneWidget,
              );
              expect(
                find.descendant(
                  of: buttons.last,
                  matching: find.text(addLabel),
                ),
                findsOneWidget,
              );

              await tester.tap(invite.hitTestable());
              await tester.pumpAndSettle();
              expect(find.text(l10n.personCreateTitle), findsNothing);
              expect(nav.calls, [#openPeopleWithoutAccounts]);

              nav.calls.clear();
              await tester.tap(add.hitTestable());
              await tester.pumpAndSettle();
              expect(find.text(l10n.personCreateTitle), findsOneWidget);
              expect(nav.calls, isEmpty);
            },
            locale: locale,
            withPlaceholder: true,
          );
        },
      );
    }

    test(
      'the Field uses the shared add flow and leaves trust-invite copy to forwarding',
      () {
        expectAddPersonOwnership();
        final en = _catalog('en');
        final ru = _catalog('ru');
        for (final key in ['personCreateEntry', 'emptyInviteSomeoneAction']) {
          expect(en[key], isA<String>());
          expect(ru[key], isA<String>());
        }
        expect(en['emptyInviteSomeoneAction'], 'Invite someone you trust');
        expect(
          ru['emptyInviteSomeoneAction'],
          'Пригласить того, кому доверяете',
        );
        final picker = File(
          'lib/features/forward/ui/widget/forward_recipient_picker.dart',
        ).readAsStringSync();
        expect(picker, contains('emptyInviteSomeoneAction'));

        final banner = File(
          'lib/features/constellation/ui/widget/constellation_no_contacts.dart',
        ).readAsStringSync();
        final oldReferences = RegExp(
          r'\bopenInvitations\b|\bemptyInviteSomeoneAction\b',
        ).allMatches(banner).map((match) => match[0]);
        expect(oldReferences, isEmpty);

        final port = File(
          'lib/ui/navigation/app_navigator.dart',
        ).readAsStringSync();
        final methods = RegExp(
          r'Future<void>\s+(\w+)\(',
        ).allMatches(port).map((match) => match[1]!).toList();
        expect(methods, contains('openPeopleWithoutAccounts'));
        expect(
          (methods.indexOf('openPeopleWithoutAccounts') -
                  methods.indexOf('openInvitations'))
              .abs(),
          1,
          reason: 'People and Invitations are adjacent navigator intents.',
        );

        final inviteKey = ru.entries
            .singleWhere(
              (entry) => entry.value == _ruInvitePlaceholders,
            )
            .key;
        expect(en[inviteKey], matches(_enInvitePlaceholders));
      },
    );
  });

  group('Separate places for new people on the Field Map', () {
    testWidgets(
      'saving another person on a crowded Field keeps their pin and marker separate',
      (tester) async {
        await _withField(
          tester,
          (field) async {
            final before = _savedPeople(field);
            expect(before, hasLength(70));
            final anchors =
                field.cubit.state.field!.resolvedAnchorProjection.anchors;
            expect(
              anchors.map((anchor) => anchor.target.id),
              unorderedEquals(before.values),
            );
            final existingPins = {
              for (final anchor in anchors)
                Offset(anchor.position.xUnits, anchor.position.yUnits),
            };

            final viewportCentre = _cameraCentre(field);
            expect(viewportCentre, isNotNull);
            await _openAppBarMenu(tester);
            expect(_cameraCentre(field), viewportCentre);
            await _choosePerson(tester, _personInMenu(_ruPersonAction));
            const name = 'Анна';
            final savedPin = await _saveAndExpectInBoundsPin(
              tester,
              field,
              name,
            );
            await field.deliverPersonChange(tester, id: _createdPersonId(70));
            final after = _savedPeople(field);
            expect(after, hasLength(71));
            expect(after, containsPair(name, _createdPersonId(70)));

            await frameConstellationFieldAtCloseDetailForTests(
              tester,
              field.cubit,
            );
            final markers = field.presentation.frame!.bodies;
            final newId = 'fh:${after[name]}';
            expect(
              markers.keys,
              containsAll([newId, ...before.values.map((id) => 'fh:$id')]),
            );
            final marker = markers[newId]!;
            expect(
              {
                'reusesPin': existingPins.contains(savedPin),
                'overlappingPeople': [
                  for (final id in before.values)
                    if (marker.overlaps(markers['fh:$id']!)) id,
                ],
              },
              {'reusesPin': false, 'overlappingPeople': <String>[]},
              reason: 'The new person saved at $savedPin needs their own place',
            );
          },
          locale: const Locale('ru'),
          initialCameraCentre: const Offset(1, 0),
          peopleAtViewportCentre: 70,
        );
      },
      tags: const ['add-person-lifecycle'],
    );

    testWidgets(
      'default saves separate named markers while canvas saves keep exact pins',
      (tester) async {
        await _withField(tester, (field) async {
          await _savePeopleFromAppBar(tester, field);
          final ids = _savedPeople(field);
          expect(ids.keys, unorderedEquals(_ruPeople));
          final graph = field.cubit.graphController;
          final positions = {
            for (final entry in ids.entries)
              entry.key: graph.getPositionForId('fh:${entry.value}'),
          };

          await frameConstellationFieldAtCloseDetailForTests(
            tester,
            field.cubit,
          );
          final frame = field.presentation.frame!;
          final labelNames = <String>[];
          final mapBounds = tester.getRect(_canvas);
          for (final entry in ids.entries) {
            final id = 'fh:${entry.value}';
            expect(find.byKey(ValueKey(id)), findsOneWidget);
            final name = find.descendant(
              of: find.byKey(ValueKey('constellation.label.$id')),
              matching: find.text(entry.key),
            );
            if (name.evaluate().length == 1) {
              final paragraph = tester.renderObject<RenderParagraph>(name);
              final bounds = tester.getRect(name);
              if (!paragraph.didExceedMaxLines &&
                  mapBounds.intersect(bounds) == bounds) {
                labelNames.add(entry.key);
              }
            }
          }
          final overlapping = _overlappingMarkers([
            for (final id in ids.values) frame.bodies['fh:$id']!,
          ]);

          // Start with Olga offscreen so selecting her result must move the map.
          final olga = ids['Ольга']!;
          final olgaPosition = positions['Ольга']!;
          graph.jumpToPosition(olgaPosition + const Offset(900, 0));
          await tester.pumpAndSettle();
          final viewport = Offset.zero & graph.viewportSize!;
          expect(
            viewport.contains(graph.sceneToViewportLocal(olgaPosition)),
            isFalse,
          );
          await _findPrivatePerson(tester, 'Ольга', olga);
          expect(field.cubit.state.selectedPhantomId, olga);
          expect(
            viewport.contains(graph.sceneToViewportLocal(olgaPosition)),
            isTrue,
          );

          await _tap(tester, _inPrivatePanel(find.byTooltip('Закрыть')));
          await leaveFieldSearch(tester);
          await _saveAtCanvasPoint(tester, field, name: 'Ирина', xUnits: 39.5);
          _expectSavedPin(field, 'Ирина', xUnits: 39.5);
          await _saveAtCanvasPoint(tester, field, name: 'Борис', xUnits: 40);
          // Reopen against the same wire endpoint with a fresh Field store.
          await tester.pumpWidget(const SizedBox.shrink());
          await field.mount(tester, enabled: true);
          _expectSavedPin(field, 'Ирина', xUnits: 39.5);
          _expectSavedPin(field, 'Борис', xUnits: 40);

          expect(
            [positions.values.toSet().length, labelNames.toSet(), overlapping],
            [4, _ruPeople.toSet(), 0],
            reason:
                'Each saved person has a distinct position, a readable label and a clear marker. Positions: $positions',
          );
        }, locale: const Locale('ru'));
      },
      tags: const ['add-person-lifecycle'],
    );

    testWidgets(
      'the empty-account banner adds separate people across centering',
      (
        tester,
      ) async {
        await _withField(tester, (field) async {
          final bannerAdd = _inBanner(
            find.text('Добавить человека'),
          ).hitTestable();
          await _tap(tester, bannerAdd);
          await _savePrivatePerson(tester, field, 'Анна');
          expect(_savedPeople(field).keys, ['Анна']);
          expect(bannerAdd, findsOneWidget);

          final graph = field.cubit.graphController;
          final viewer = graph.getPositionForId('fp:${_viewer.id}');
          graph.jumpToPosition(viewer + const Offset(900, 0));
          await tester.pumpAndSettle();
          final viewport = Offset.zero & graph.viewportSize!;
          expect(
            viewport.contains(graph.sceneToViewportLocal(viewer)),
            isFalse,
          );
          await _centerMap(tester);
          expect(viewport.contains(graph.sceneToViewportLocal(viewer)), isTrue);
          expect(bannerAdd, findsOneWidget);
          await _tap(tester, bannerAdd);
          await _savePrivatePerson(tester, field, 'Иван');

          final ids = _savedPeople(field);
          expect(ids.keys, unorderedEquals(['Анна', 'Иван']));
          await frameConstellationFieldAtCloseDetailForTests(
            tester,
            field.cubit,
          );
          final frame = field.presentation.frame!;
          final markers = [
            for (final id in ids.values) frame.bodies['fh:$id']!,
          ];
          expect(
            (
              markers.map((rect) => rect.center).toSet().length,
              _overlappingMarkers(markers),
            ),
            (2, 0),
            reason:
                'The two banner saves should leave separate markers. Markers: $markers',
          );
        }, locale: const Locale('ru'));
      },
      tags: const ['add-person-lifecycle'],
    );

    testWidgets('linked accounts take over their own saved places', (
      tester,
    ) async {
      const contacts = {'Umarina000001': 'Марина', 'Uoleg00000001': 'Олег'};
      await _withField(
        tester,
        (field) async {
          await _savePeopleFromAppBar(tester, field);
          final ids = _savedPeople(field);
          expect(ids.keys, unorderedEquals(_ruPeople));
          final graph = field.cubit.graphController;
          final saved = {
            for (final entry in ids.entries)
              entry.key: graph.getPositionForId('fh:${entry.value}'),
          };
          expect(
            field.cubit.state.field!.resolvedAnchorProjection.anchors.map(
              (anchor) => anchor.target.id,
            ),
            unorderedEquals(ids.values),
            reason: 'The two accounts have no pins before linking',
          );
          final replacements = {
            'Ольга': contacts.entries.first,
            'Павел': contacts.entries.last,
          };
          for (final entry in replacements.entries) {
            final id = ids[entry.key]!;
            await _findPrivatePerson(tester, entry.key, id);
            await _tap(
              tester,
              _inPrivatePanel(find.text('Этот человек уже в Тентуре…')),
            );
            await _tap(
              tester,
              find.widgetWithText(ListTile, entry.value.value),
            );
            expect(_savedPeople(field), isNot(contains(entry.key)));
            expect(graph.getPositionOrNullForId('fh:$id'), isNull);
            expect(
              graph.nodes
                  .where((node) => node.graphNodeId == 'fp:${entry.value.key}')
                  .map((node) => node.label),
              [entry.value.value],
            );
            await leaveFieldSearch(tester);
          }

          final positionsAfterLink = {
            for (final name in _ruPeople)
              name: graph.getPositionForId(
                replacements.containsKey(name)
                    ? 'fp:${replacements[name]!.key}'
                    : 'fh:${ids[name]}',
              ),
          };
          expect(positionsAfterLink, saved);
          expect(
            positionsAfterLink.values.toSet(),
            hasLength(4),
            reason:
                'The two linked accounts and two private people should occupy four places. Positions: $positionsAfterLink',
          );
        },
        locale: const Locale('ru'),
        contacts: contacts,
      );
    }, tags: const ['add-person-lifecycle']);
  });

  group('Adding people when the Field camera cannot supply a pin', () {
    testWidgets(
      'the Map menu keeps a free centre and falls back to the nearest edge',
      (
        tester,
      ) async {
        await _withField(tester, (field) async {
          const name = 'Анна';
          field.cubit.graphController.zoomOut(0.001);
          // First verify that a free in-bounds viewport centre is still used.
          await _setCameraCentre(tester, field, const Offset(5, 5));
          final centrePin = await _openPlacementSheet(tester, field);
          expect(centrePin.dx, closeTo(5, 0.01));
          expect(centrePin.dy, closeTo(5, 0.01));
          expect(
            await _saveAndExpectInBoundsPin(tester, field, name),
            centrePin,
          );

          await _setCameraCentre(tester, field, const Offset(60, 10));
          final edgePin = await _openPlacementSheet(tester, field);
          const nearestEdge = Offset(40, 10);
          final personBodyInUnits =
              kConstellationDragPersonBodySize.width /
              kConstellationRingUnitPixels;
          expect(
            (edgePin - nearestEdge).distance,
            lessThanOrEqualTo(personBodyInUnits),
          );
          expect(
            await _saveAndExpectInBoundsPin(tester, field, 'Иван'),
            edgePin,
          );
        }, locale: const Locale('ru'));
      },
      tags: const ['add-person-lifecycle'],
    );

    testWidgets(
      'at minimum zoom the Map saves an in-bounds person visible on Map',
      (
        tester,
      ) async {
        await _withField(
          tester,
          (field) async {
            final graph = field.cubit.graphController;
            final scaleBeforeZoom = graph.cameraScale;
            graph.zoomOut(0.001);
            final minimumScale = graph.cameraScale;
            expect(minimumScale, lessThan(scaleBeforeZoom));
            graph.zoomOut(0.5);
            expect(graph.cameraScale, closeTo(minimumScale, 1e-9));

            await _setCameraCentre(tester, field, const Offset(70, -70));
            expect(graph.cameraScale, closeTo(minimumScale, 1e-9));
            final initialPin = await _openPlacementSheet(tester, field);
            final units = await _saveAndExpectInBoundsPin(
              tester,
              field,
              'Anna',
            );
            expect(units, initialPin);

            // Deliver the normal invalidation against the wire snapshot updated
            // by the create mutation, then check the map.
            await field.deliverPersonChange(tester);
            field.expectPersonOnMap(_scenePoint(units));
          },
          contacts: const {'Umarina000001': 'Marina'},
          desktopSize: const Size(1280, 800),
        );
      },
      tags: const ['add-person-lifecycle'],
    );

    testWidgets(
      'the Map menu saves a distinct in-bounds pin when the edge pin is occupied',
      (
        tester,
      ) async {
        await _withField(tester, (field) async {
          await _saveAtCanvasPoint(tester, field, name: 'Анна', xUnits: 40);
          final occupied = _savedPin(field, 'Анна');
          expect(occupied.xUnits, 40);
          final occupiedPin = Offset(occupied.xUnits, occupied.yUnits);

          await _setCameraCentre(tester, field, Offset(60, occupiedPin.dy));
          final initialPin = await _openPlacementSheet(tester, field);
          expect((initialPin - occupiedPin).distance, greaterThan(0.01));
          expect(
            await _saveAndExpectInBoundsPin(tester, field, 'Иван'),
            initialPin,
          );
        }, locale: const Locale('ru'));
      },
      tags: const ['add-person-lifecycle'],
    );

    testWidgets(
      'a freshly opened Map can add a person with an off-centre starting camera',
      (
        tester,
      ) async {
        await _withField(
          tester,
          (field) async {
            await _openPlacementSheet(tester, field);
            await _saveAndExpectInBoundsPin(tester, field, 'Anna');
          },
          initialCameraCentre: const Offset(70, 0),
          contacts: const {'Umarina000001': 'Marina'},
        );
      },
      tags: const ['add-person-lifecycle'],
    );

    testWidgets(
      'the empty Map banner opens the person sheet with the camera off-centre',
      (
        tester,
      ) async {
        await _withField(tester, (field) async {
          expect(
            _inBanner(
              find.text(lookupL10n(field.locale).constellationNoContactsTitle),
            ),
            findsOneWidget,
          );
          expect(field.cubit.state.field!.phantoms, isEmpty);
          await _setCameraCentre(tester, field, const Offset(60, 0));
          await _openPlacementSheet(tester, field, fromBanner: true);
          await _saveAndExpectInBoundsPin(tester, field, 'Анна');
        }, locale: const Locale('ru'));
      },
      tags: const ['add-person-lifecycle'],
    );
  });

  group('Adding people in the default Field', () {
    for (final (gesture, rightClick) in [
      ('right-clicking', true),
      ('long-pressing', false),
    ]) {
      testWidgets('$gesture the canvas opens the add-person sheet', (
        tester,
      ) async {
        await _withField(tester, (_) async {
          await _openCanvasMenu(
            tester,
            _emptyPoint(tester),
            rightClick: rightClick,
          );
          _expectPublicCopy();
          await _choosePerson(tester, find.text(_canvasAction).hitTestable());
          _expectSheet();
          _expectPublicCopy();
        }, enabled: null);
      }, tags: const ['add-person-lifecycle']);
    }

    testWidgets(
      'the app bar adds five tagged people and copies one invite within the tap budget',
      (tester) async {
        const people = {
          'Anna': 'Gardening',
          'Mateo': 'Neighbours',
          'Leila': 'Gardening',
          'Nina': 'Neighbours',
          'Omar': 'Gardening',
        };
        final clipboard = _recordClipboard(tester);
        await _withField(tester, (field) async {
          var taps = 0;
          var inviteStepTaps = 0;
          Future<void> tapInviteStep(Finder target) async {
            inviteStepTaps++;
            await _tap(tester, target);
            _expectPublicCopy();
          }

          Future<void> tap(Finder target) async {
            taps++;
            await _tap(tester, target);
            _expectPublicCopy();
          }

          _expectPublicCopy();
          for (final entry in people.entries) {
            final copyInvite = entry.key == people.keys.last;
            await tap(find.byKey(_appBarAdd));
            expect(
              _personInMenu().hitTestable(),
              findsOneWidget,
              reason: 'The default app-bar menu offers Add person',
            );
            await tap(_personInMenu());
            _expectSheet();
            await tap(_name);
            await _enterName(tester, entry.key);
            _expectPublicCopy();
            final tag = find.ancestor(
              of: find.text(entry.value),
              matching: find.byType(FilterChip),
            );
            await tap(tag);
            await tap(addPersonAction('en'));
            expect(personAddedHeading('en', entry.key), findsOneWidget);
            if (copyInvite) {
              await tapInviteStep(copyPersonInvite('en'));
            } else {
              await tapInviteStep(skipPersonInvite('en'));
            }
          }

          _expectInvitePayload(
            clipboard.single,
            _personalLine.replaceFirst('Anna', people.keys.last),
          );
          expect(
            taps,
            lessThanOrEqualTo(_addFivePeopleTapBudget),
            reason:
                'Adding five tagged people and copying one invite took '
                '$taps taps (budget $_addFivePeopleTapBudget).',
          );
          _expectInlineCopyConfirmation();

          await tapInviteStep(finishPersonInvite('en'));
          expect(inviteStepTaps, 6);
          expect(personAddedHeading('en', people.keys.last), findsNothing);
          final invitedId = field.invites.single.variables['id'];
          await field.deliverPersonChange(tester, id: invitedId! as String);
          final snapshot = field.cubit.state.field!;
          final saved = snapshot.phantoms;
          expect(saved, hasLength(people.length));
          expect(
            {for (final person in saved) person.displayName: person.ownTagIds},
            {
              for (final entry in people.entries)
                entry.key: [_tags[entry.value]],
            },
          );
          expect(
            snapshot.resolvedAnchorProjection.anchors.map(
              (anchor) => anchor.target.id,
            ),
            unorderedEquals(saved.map((person) => person.id)),
          );
          expect(
            {
              for (final person in saved)
                person.displayName: person.inviteState.name,
            },
            {
              for (final name in people.keys)
                name: name == people.keys.last ? 'live' : 'none',
            },
          );
          expect(
            saved.singleWhere((person) => person.id == invitedId).displayName,
            people.keys.last,
          );
        }, enabled: null);
      },
      tags: const ['add-person-lifecycle'],
    );
  });

  testWidgets(
    'holding an empty point offers a person alongside Request and Post',
    (
      tester,
    ) async {
      await _withField(tester, (field) async {
        await _openCanvasMenu(tester, _emptyPoint(tester));
        await _choosePerson(tester, find.text(_canvasAction));
        _expectSheet();
        expect(field.creates, isEmpty);
      });
    },
    tags: const ['add-person-lifecycle'],
  );

  testWidgets('right-clicking an empty point opens the same add-person sheet', (
    tester,
  ) async {
    await _withField(tester, (field) async {
      await _openCanvasMenu(tester, _emptyPoint(tester), rightClick: true);
      await _choosePerson(tester, find.text(_canvasAction));
      _expectSheet();
      expect(field.creates, isEmpty);
    });
  }, tags: const ['add-person-lifecycle']);

  for (final (gesture, rightClick) in [
    ('long-press', false),
    ('secondary-click', true),
  ]) {
    testWidgets(
      'Field creation keeps the $gesture point, name and emoji when saving from the canvas',
      (
        tester,
      ) async {
        await _withField(tester, (field) async {
          final point = _emptyPoint(tester);
          final scene = field.sceneAt(tester, point);
          await _openCanvasMenu(tester, point, rightClick: rightClick);
          await _choosePerson(tester, find.text(_canvasAction));
          expect(_entered(tester, _name), isEmpty);
          expect(field.cubit.isNewOnField(_newPerson), isFalse);
          await _enterName(tester, '  Anna  ');

          const emoji = '😀';
          final copy = lookupL10n(const Locale('en'));
          await _tap(tester, find.byTooltip(copy.personCreateAvatar));
          await _tap(tester, find.text(copy.composerEmojiButtonTooltip));
          await _tap(tester, find.text(emoji).hitTestable().first);
          await tester.pump(kTenturaSheetCloseTapShield);
          await _addThenSkip(tester, 'en', 'Anna');

          field.expectCreatedAt(scene, emoji: emoji);
          expect(field.cubit.isNewOnField(_newPerson), isTrue);
          expect(
            field.invites,
            isEmpty,
            reason: 'saving alone mints no invite',
          );
          expect(field.tagWrites, isEmpty, reason: 'no tags were selected');
          await field.deliverPersonChange(tester);
          field.expectPersonOnMap(scene, emoji: emoji);
          await _openAppBarMenu(tester);
          expect(_personInMenu().hitTestable(), findsOneWidget);
          expect(find.text(_canvasAction), findsNothing);
        });
      },
      tags: const ['add-person-lifecycle'],
    );
  }

  testWidgets('the app-bar add menu saves a pin at the viewport centre', (
    tester,
  ) async {
    await _withField(tester, (field) async {
      final centre = field.sceneAt(tester, tester.getCenter(_canvas));
      await _openAppBarMenu(tester);
      await _choosePerson(tester, _personInMenu());
      _expectSheet();
      await _enterName(tester, 'Anna');
      await _addThenSkip(tester, 'en', 'Anna');

      field.expectCreatedAt(centre);
      await field.deliverPersonChange(tester);
      field.expectPersonOnMap(centre);
    });
  }, tags: const ['add-person-lifecycle']);

  testWidgets(
    'the empty Field offers Add person and gains an invite after saving',
    (
      tester,
    ) async {
      await _withField(tester, (field) async {
        expect(_inBanner(_enabledButtons), findsOneWidget);
        final emptyFieldTitle = _inBanner(
          find.text('No one is on your Field yet'),
        );
        expect(emptyFieldTitle, findsOneWidget);
        final centre = field.sceneAt(tester, tester.getCenter(_canvas));
        final add = _personInBanner.hitTestable();
        await _choosePerson(tester, add);
        _expectSheet();
        await _enterName(tester, 'Anna');
        await _addThenSkip(tester, 'en', 'Anna');

        field.expectCreatedAt(centre);
        await field.deliverPersonChange(tester);
        field.expectPersonOnMap(centre);
        _expectBannerInvite();
        expect(emptyFieldTitle, findsNothing);
        expect(
          _inBanner(find.text('No contacts with accounts on your Field yet')),
          findsOneWidget,
        );
      });
    },
    tags: const ['add-person-lifecycle'],
  );

  testWidgets('the rollout gate hides each add-person entry until enabled', (
    tester,
  ) async {
    await _withField(tester, (field) async {
      expect(_banner, findsOneWidget);
      expect(_inBanner(_enabledButtons), findsNothing);
      expect(_personInBanner, findsNothing);
      await _openCanvasMenu(tester, _emptyPoint(tester));
      expect(find.text(_canvasAction), findsNothing);
      await _dismissOverlay(tester);
      await _openAppBarMenu(tester);
      expect(_personInMenu(), findsNothing);
      await _dismissOverlay(tester);

      await field.mount(tester, enabled: true);
      expect(_personInBanner.hitTestable(), findsOneWidget);
      await _openCanvasMenu(tester, _emptyPoint(tester), rightClick: true);
      expect(find.text(_canvasAction), findsOneWidget);
      await _dismissOverlay(tester);
      await _openAppBarMenu(tester);
      expect(_personInMenu(), findsOneWidget);
    }, enabled: false);
  });

  testWidgets('names below three trimmed characters cannot save or invite', (
    tester,
  ) async {
    await _withField(tester, (field) async {
      await _openFromAppBar(tester);
      final add = addPersonAction('en');
      for (final name in ['Al', '  Al  ']) {
        await _enterName(tester, name);
        expect(add, findsOneWidget);
        expect(tester.widget<FilledButton>(add).enabled, isFalse);
        expect(copyPersonInvite('en'), findsNothing);
        expect(sharePersonInvite('en'), findsNothing);
        await tester.ensureVisible(add);
        await tester.tap(add, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(field.creates, isEmpty);
        expect(field.invites, isEmpty);
      }

      await _enterName(tester, '  Ann  ');
      await _addThenSkip(tester, 'en', 'Ann');
      expect(field.creates.single.variables['name'], 'Ann');
    });
  }, tags: const ['add-person-lifecycle']);

  testWidgets('the name field accepts at most 32 characters', (tester) async {
    await _withField(tester, (field) async {
      await _openFromAppBar(tester);
      const limit = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ123456';
      await _enterName(tester, '${limit}789');
      expect(_entered(tester, _name), limit);
      await _addThenSkip(tester, 'en', limit);
      expect(field.creates.single.variables['name'], limit);
    });
  }, tags: const ['add-person-lifecycle']);

  testWidgets(
    'saving selected tags adds the newly created person to each tag',
    (
      tester,
    ) async {
      await _withField(tester, (field) async {
        await _openFromAppBar(tester);
        await _enterName(tester, 'Anna');
        for (final tag in _tags.keys) {
          await _tap(tester, find.text(tag));
        }
        await _addThenSkip(tester, 'en', 'Anna');

        expect(field.creates, hasLength(1));
        final writes = field.tagWrites;
        expect(writes, isNotEmpty);
        expect(
          writes.expand((call) => call.variables['ops'] as List<Object?>),
          unorderedEquals([
            for (final id in _tags.values)
              allOf(
                containsPair('tagId', id),
                containsPair('personId', _newPerson),
                containsPair('op', 'add'),
              ),
          ]),
        );
        expect(
          field.sent.indexOf(writes.first),
          greaterThan(
            field.sent.indexOf(field.creates.single),
          ),
        );
      });
    },
    tags: const ['add-person-lifecycle'],
  );

  testWidgets(
    'the invite line uses the final saved name and accepts an edit',
    (
      tester,
    ) async {
      await _withField(tester, (field) async {
        await _openFromAppBar(tester);
        await _enterName(tester, 'Anna');
        expect(_message, findsNothing);
        await _enterName(tester, 'Mira');
        expect(_message, findsNothing);
        expect(field.creates, isEmpty);
        await _tap(tester, addPersonAction('en'));
        expect(_name, findsNothing);
        expect(personAddedHeading('en', 'Mira'), findsOneWidget);
        expect(
          _entered(tester, _message),
          _personalLine.replaceFirst('Anna', 'Mira'),
        );
        await tester.ensureVisible(_message);
        await tester.enterText(_message, _editedLine);
        expect(_entered(tester, _message), _editedLine);
        expect(field.creates.single.variables['name'], 'Mira');
        expect(field.invites, isEmpty);
      });
    },
    tags: const ['add-person-lifecycle'],
  );

  testWidgets(
    'copy puts the personal line and ensured link on the clipboard and '
    'further sharing reuses the invite',
    (tester) async {
      final clipboard = _recordClipboard(tester);
      final shares = _recordShares(tester);
      await _withField(tester, (field) async {
        await _openFromAppBar(tester);
        await _enterName(tester, 'Anna');
        await _tap(tester, addPersonAction('en'));
        expect(personAddedHeading('en', 'Anna'), findsOneWidget);
        expect(field.invites, isEmpty);
        await tester.ensureVisible(_message);
        await tester.enterText(_message, _editedLine);
        await tester.pump();
        await _tap(tester, copyPersonInvite('en'));
        expect(field.creates.single.variables['name'], 'Anna');
        expect(field.invites.single.variables, {'id': _newPerson});
        expect(
          field.sent.indexOf(field.invites.single),
          greaterThan(
            field.sent.indexOf(field.creates.single),
          ),
        );
        _expectInvitePayload(clipboard.single, _editedLine);
        _expectInlineCopyConfirmation();

        expect(finishPersonInvite('en'), findsOneWidget);
        await _tap(tester, sharePersonInviteAgain('en'));
        _expectInvitePayload(shares.single['text'], _editedLine);
        expect(field.creates, hasLength(1));
        expect(
          field.invites.map((call) => call.variables['id']),
          [_newPerson],
        );
      });
    },
    tags: const ['add-person-lifecycle'],
  );

  testWidgets(
    'sharing after adding a person sends their prefilled message and invite link',
    (tester) async {
      final shares = _recordShares(tester);
      await _withField(tester, (field) async {
        await _openFromAppBar(tester);
        await _enterName(tester, 'Anna');
        expect(field.creates, isEmpty);
        expect(field.invites, isEmpty);
        await _tap(tester, addPersonAction('en'));
        expect(personAddedHeading('en', 'Anna'), findsOneWidget);
        expect(field.invites, isEmpty);
        await _tap(tester, sharePersonInvite('en'));

        expect(field.creates.single.variables['name'], 'Anna');
        expect(field.invites.single.variables, {'id': _newPerson});
        expect(
          field.sent.indexOf(field.invites.single),
          greaterThan(
            field.sent.indexOf(field.creates.single),
          ),
        );
        _expectInvitePayload(shares.single['text'], _personalLine);
      });
    },
    tags: const ['add-person-lifecycle'],
  );

  testWidgets('Russian phone menus, banner and sheet use the Russian catalog', (
    tester,
  ) async {
    await _withField(tester, (_) async {
      final context = tester.element(find.byType(ConstellationBody));
      expect(Localizations.localeOf(context), const Locale('ru'));
      expect(MediaQuery.sizeOf(context), kPhoneSurface);

      await _openCanvasMenu(tester, _emptyPoint(tester));
      final en = _catalog('en');
      final ru = _catalog('ru');
      final canvas = _localized(en, ru, _canvasAction);
      final person = ru['personCreateEntry']! as String;
      await _choosePerson(tester, find.text(canvas));
      final save = addPersonAction('ru');
      expect(save, findsOneWidget);
      final name = _editableNamed(RegExp('имя', caseSensitive: false));
      final message = _editableNamed(
        RegExp('приглашен|сообщени', caseSensitive: false),
      );
      expect(message, findsNothing);

      void expectRussianField(Finder field) {
        final textField = find.ancestor(
          of: field,
          matching: find.byType(TextField),
        );
        final label = tester.widget<TextField>(textField).decoration?.labelText;
        expect(ru.values, contains(label));
        expect(en.values, isNot(contains(label)));
      }

      expectRussianField(name);
      final tags = _localized(en, ru, 'Tags');
      expect(find.text(tags).hitTestable(), findsOneWidget);
      final avatar = _localized(en, ru, 'Edit avatar');
      await _tap(tester, find.byTooltip(avatar));
      final emoji = _localized(en, ru, 'Emoji');
      expect(find.text(emoji).hitTestable(), findsOneWidget);
      await _dismissOverlay(tester);
      await tester.ensureVisible(name);
      await tester.enterText(name, 'Анна');
      await tester.pump();
      await _tap(tester, save);
      expect(personAddedHeading('ru', 'Анна'), findsOneWidget);
      expectRussianField(message);
      for (final action in [
        copyPersonInvite('ru'),
        sharePersonInvite('ru'),
        skipPersonInvite('ru'),
      ]) {
        expect(action, findsOneWidget);
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        expect(action.hitTestable(), findsOneWidget);
      }
      final placeholder = RegExp(r'\{[^{}]+\}');
      final templateKey = en.entries.singleWhere((entry) {
        final text = entry.value;
        return !entry.key.startsWith('@') &&
            text is String &&
            text.replaceFirst(placeholder, 'Anna') == _personalLine;
      }).key;
      final translated = ru[templateKey];
      expect(
        translated,
        isA<String>(),
        reason: 'the personal line has a Russian translation',
      );
      final russianLine = (translated! as String).replaceAll(
        placeholder,
        'Анна',
      );
      expect(russianLine, contains('Анна'));
      expect(russianLine, matches(RegExp('[А-Яа-яЁё]')));
      expect(_entered(tester, message), russianLine);

      final internalWord = RegExp('phantom|фантом', caseSensitive: false);
      for (final catalog in [en, ru]) {
        expect(
          catalog.entries.where(
            (entry) {
              final text = entry.value;
              return !entry.key.startsWith('@') &&
                  text is String &&
                  internalWord.hasMatch(text);
            },
          ),
          isEmpty,
        );
      }
      expect(tester.takeException(), isNull);
      await _tap(tester, skipPersonInvite('ru'));

      await _openAppBarMenu(tester);
      await _choosePerson(tester, _personInMenu(person));
      expect(save, findsOneWidget);
      await _dismissOverlay(tester);

      _expectBannerInvite(language: 'ru');
      await _choosePerson(
        tester,
        _inBanner(
          find.text(lookupL10n(const Locale('ru')).personCreateEntry),
        ).hitTestable(),
      );
      expect(save, findsOneWidget);
      expect(tester.takeException(), isNull);
    }, locale: const Locale('ru'));
  }, tags: const ['add-person-lifecycle']);
}

Offset _scenePoint(Offset units) {
  final point = constellationV1AnchorToPoint(
    ConstellationAnchorPosition(
      xUnits: units.dx,
      yUnits: units.dy,
      coordinateSpaceVersion: 1,
    ),
  );
  return Offset(point.x, point.y);
}

Future<void> _setCameraCentre(
  WidgetTester tester,
  _FieldHarness field,
  Offset units, {
  bool resetScale = false,
}) async {
  final centre = _scenePoint(units);
  field.cubit.graphController.jumpToPosition(centre, resetScale: resetScale);
  await tester.pump();
  expect((_cameraCentre(field)! - centre).distance, lessThan(0.01));
}

Offset? _cameraCentre(_FieldHarness field) {
  final graph = field.cubit.graphController;
  return graph.viewportSize == null
      ? null
      : graph.viewportLocalToScene(graph.viewportSize!.center(Offset.zero));
}

Future<Offset> _openPlacementSheet(
  WidgetTester tester,
  _FieldHarness field, {
  bool fromBanner = false,
}) async {
  final l10n = lookupL10n(field.locale);
  if (fromBanner) {
    await _choosePerson(
      tester,
      _inBanner(find.text(l10n.personCreateEntry)).hitTestable(),
    );
  } else {
    final centre = _cameraCentre(field);
    // Open the zero-animation menu without advancing the map's settle-back
    // timer. The tap should use the camera position the user is looking at.
    await tester.tap(find.byKey(_appBarAdd).hitTestable());
    await tester.pump();
    await tester.pump();
    expect(_cameraCentre(field), centre);
    await _choosePerson(
      tester,
      _personInMenu(l10n.personCreateEntry).hitTestable(),
    );
  }
  expect(
    [
      addPersonAction(l10n.localeName).evaluate().length,
      find
          .text(l10n.personCreateOutsideField, findRichText: true)
          .evaluate()
          .length,
    ],
    [1, 0],
    reason:
        'Adding a person should open the create sheet without a placement snack.',
  );
  final input = _editableNamed(l10n.personCreateName);
  expect(input, findsOneWidget);
  expect(tester.takeException(), isNull);

  // The adaptive sheet's position is private to the widget tree and has no
  // visible control. Read it before saving, when it still holds the opening pin.
  final sheet = find.ancestor(
    of: input,
    matching: find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == '_PhantomCreateSheet',
    ),
  );
  expect(sheet, findsOneWidget);
  final dynamic createSheet = tester.widget(sheet);
  // The concrete widget type is library-private.
  // ignore: avoid_dynamic_calls
  final position = createSheet.position as ConstellationAnchorPosition;
  expect(position.coordinateSpaceVersion, 1);
  expect(
    position.xUnits,
    inInclusiveRange(-40, 40),
    reason: 'The sheet must open with an in-bounds horizontal position',
  );
  expect(
    position.yUnits,
    inInclusiveRange(-40, 40),
    reason: 'The sheet must open with an in-bounds vertical position',
  );
  return Offset(position.xUnits, position.yUnits);
}

Future<Offset> _saveAndExpectInBoundsPin(
  WidgetTester tester,
  _FieldHarness field,
  String name,
) async {
  final l10n = lookupL10n(field.locale);
  final input = _editableNamed(l10n.personCreateName);
  final createCount = field.creates.length;
  await tester.enterText(input, name);
  await tester.pump();
  await _addThenSkip(tester, l10n.localeName, name);
  expect(input, findsNothing);
  expect(field.creates, hasLength(createCount + 1));
  final variables = field.creates.last.variables;
  expect(variables['name'], name);
  final position = variables['position']! as Map<String, Object?>;
  expect(position['coordinateSpaceVersion'], 1);
  expect(
    position['xUnits'],
    inInclusiveRange(-40, 40),
    reason: 'The saved pin must stay within the horizontal Field bounds',
  );
  expect(
    position['yUnits'],
    inInclusiveRange(-40, 40),
    reason: 'The saved pin must stay within the vertical Field bounds',
  );
  expect(tester.takeException(), isNull);
  return Offset(
    (position['xUnits']! as num).toDouble(),
    (position['yUnits']! as num).toDouble(),
  );
}

Future<void> _centerMap(WidgetTester tester) =>
    _tap(tester, find.byTooltip('Центрировать'));

Future<void> _savePeopleFromAppBar(
  WidgetTester tester,
  _FieldHarness field,
) async {
  for (final name in _ruPeople) {
    await _centerMap(tester);
    await _openAppBarMenu(tester);
    await _tap(tester, _personInMenu(_ruPersonAction));
    await _savePrivatePerson(tester, field, name);
  }
}

Future<void> _savePrivatePerson(
  WidgetTester tester,
  _FieldHarness field,
  String name,
) async {
  final input = _editableNamed('Имя');
  await tester.enterText(input, name);
  await tester.pump();
  await _addThenSkip(tester, 'ru', name);
  expect(
    input,
    findsNothing,
    reason: 'The form stays closed after adding $name',
  );
  expect(field.creates.last.variables['name'], name);
  final id = _createdPersonId(field.creates.length - 1);
  await field.deliverPersonChange(tester, id: id);
  expect(_savedPeople(field), contains(name));
  expect(tester.takeException(), isNull);
}

Future<void> _saveAtCanvasPoint(
  WidgetTester tester,
  _FieldHarness field, {
  required String name,
  required double xUnits,
}) async {
  final body = find.byType(ConstellationBody);
  final context = tester.element(body);
  final point = constellationV1AnchorToPoint(
    ConstellationAnchorPosition(
      xUnits: xUnits,
      yUnits: 1.25,
      coordinateSpaceVersion: 1,
    ),
  );
  // Open the production menu with an exact scene coordinate, independently
  // of the camera's fractional translation and scale on the phone.
  unawaited(
    showConstellationCreateMenu(
      context,
      cubit: field.cubit,
      composer: maybeConstellationComposer(context)!,
      globalPosition: tester.getCenter(body),
      scenePosition: Offset(point.x, point.y),
    ),
  );
  await tester.pumpAndSettle();
  await _tap(
    tester,
    _personInMenu('Добавить человека, которого ещё нет в Тентуре'),
  );
  await _savePrivatePerson(tester, field, name);
}

void _expectSavedPin(
  _FieldHarness field,
  String name, {
  required double xUnits,
}) {
  final point = _savedPin(field, name);
  expect(
    (point.xUnits, point.yUnits, point.coordinateSpaceVersion),
    (xUnits, 1.25, 1),
    reason: '$name should keep the selected canvas point',
  );
}

ConstellationAnchorPosition _savedPin(_FieldHarness field, String name) {
  final target = ConstellationAnchorPhantomTarget(_savedPeople(field)[name]!);
  return field.cubit.state.confirmedProjection!.anchors
      .singleWhere((anchor) => anchor.target == target)
      .position;
}

Map<String, String> _savedPeople(_FieldHarness field) {
  final people = field.cubit.state.field!.phantoms;
  final ids = {for (final person in people) person.displayName: person.id};
  expect(ids, hasLength(people.length), reason: 'One entry per saved name');
  return ids;
}

Finder _inPrivatePanel(Finder child) =>
    find.descendant(of: find.byType(PhantomContextPanel), matching: child);

Future<void> _findPrivatePerson(
  WidgetTester tester,
  String name,
  String id,
) async {
  await _tap(tester, find.byKey(const Key('constellation.app_bar.search')));
  await tester.pumpAndSettle();
  final searchField = find.byType(TenturaSearchField);
  expect(searchField, findsOneWidget);
  await tester.enterText(searchField, name);
  await tester.pumpAndSettle();
  final result = find.byKey(Key('constellation.field_search.phantom.$id'));
  expect(
    find.descendant(of: result, matching: find.text(name)),
    findsOneWidget,
  );
  await _tap(tester, result);
  expect(_inPrivatePanel(find.text(name)), findsOneWidget);
}

int _overlappingMarkers(List<Rect> markers) => [
  for (final (index, marker) in markers.indexed)
    for (final other in markers.skip(index + 1))
      if (marker.overlaps(other)) (marker, other),
].length;

void _expectBannerInvite({String language = 'en'}) {
  expect(_banner, findsOneWidget);
  final label = language == 'ru'
      ? _ruInvitePlaceholders
      : _enInvitePlaceholders;
  expect(_inBanner(find.textContaining(label)).hitTestable(), findsOneWidget);
}

void _expectSheet() {
  expect(_name, findsOneWidget);
  expect(addPersonAction('en'), findsOneWidget);
  expect(copyPersonInvite('en'), findsNothing);
  expect(sharePersonInvite('en'), findsNothing);
}

void _expectPublicCopy() {
  expect(
    find.textContaining(
      RegExp(r'\bphantom\b', caseSensitive: false),
      findRichText: true,
    ),
    findsNothing,
    reason: 'The Field, menus, sheet and messages use public terminology',
  );
}

Offset _emptyPoint(WidgetTester tester) =>
    tester.getRect(_canvas).bottomRight - const Offset(100, 85);

Future<void> _openCanvasMenu(
  WidgetTester tester,
  Offset point, {
  bool rightClick = false,
}) async {
  if (rightClick) {
    await tester.tapAt(
      point,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
  } else {
    await tester.longPressAt(point);
  }
  await tester.pumpAndSettle();
  expect(find.byKey(_requestItem), findsOneWidget);
  expect(find.byKey(_postItem), kPostsEnabled ? findsOneWidget : findsNothing);
}

Future<void> _openAppBarMenu(WidgetTester tester) async {
  final plus = find.byKey(_appBarAdd).hitTestable();
  expect(plus, findsOneWidget);
  await _tap(tester, plus);
  expect(find.bySubtype<PopupMenuItem<dynamic>>().hitTestable(), findsWidgets);
}

Future<void> _openFromAppBar(WidgetTester tester) async {
  await _openAppBarMenu(tester);
  await _choosePerson(tester, _personInMenu());
}

Future<void> _choosePerson(WidgetTester tester, Finder choice) async {
  expect(
    choice,
    findsOneWidget,
    reason: 'the entry point offers adding a person',
  );
  await _tap(tester, choice);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _addThenSkip(
  WidgetTester tester,
  String locale,
  String name,
) async {
  await _tap(tester, addPersonAction(locale));
  final heading = personAddedHeading(locale, name);
  expect(heading, findsOneWidget);
  await _tap(tester, skipPersonInvite(locale));
  expect(heading, findsNothing);
}

Future<void> _enterName(WidgetTester tester, String name) async {
  await tester.ensureVisible(_name);
  await tester.enterText(_name, name);
  await tester.pump();
}

String _entered(WidgetTester tester, Finder field) =>
    tester.widget<EditableText>(field).controller.text;

Future<void> _dismissOverlay(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(ConstellationBody))).pop();
  await tester.pumpAndSettle();
}

Map<String, Object?> _catalog(String locale) =>
    jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
        as Map<String, Object?>;

String _localized(
  Map<String, Object?> en,
  Map<String, Object?> ru,
  String label,
) {
  final values = en.entries
      .where((entry) => entry.value == label)
      .map((entry) => ru[entry.key])
      .whereType<String>()
      .toSet();
  expect(values, hasLength(1), reason: 'the catalogs translate "$label"');
  final translated = values.single;
  expect(translated, matches(RegExp('[А-Яа-яЁё]')));
  return translated;
}

void _expectInlineCopyConfirmation() {
  expect(
    find.widgetWithText(TenturaStatusText, '✓ Link copied').hitTestable(),
    findsOneWidget,
  );
  expect(find.byType(SnackBar), findsNothing);
}

void _expectInvitePayload(Object? payload, String line) {
  expect(payload, isA<String>());
  final text = payload! as String;
  expect(text, startsWith(line));
  final afterLine = text.substring(line.length);
  expect(afterLine, matches(RegExp(r'^\s+')));
  final url = afterLine.trim();
  expect(url, matches(RegExp(r'^https?://\S+$')));
  expect(Uri.parse(url).path, '/invite/$_code');
}

List<String> _recordClipboard(WidgetTester tester) {
  final writes = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        writes.add(
          (call.arguments as Map<Object?, Object?>)['text']! as String,
        );
      }
      return null;
    });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return writes;
}

List<Map<Object?, Object?>> _recordShares(WidgetTester tester) {
  final shares = <Map<Object?, Object?>>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(_shareChannel, (call) async {
      expect(call.method, 'share');
      shares.add(call.arguments as Map<Object?, Object?>);
      return 'dev.fluttercommunity.plus/share/success';
    });
  addTearDown(() => messenger.setMockMethodCallHandler(_shareChannel, null));
  return shares;
}

class _Account implements ConstellationAccountPort {
  @override
  Stream<String> get currentAccountChanges => Stream.value(_viewer.id);
}

const _tags = {'Gardening': 'tag-gardening', 'Neighbours': 'tag-neighbours'};

String _createdPersonId(int index) =>
    index == 0 ? _newPerson : 'PH${index.toString().padLeft(12, '0')}';

Future<void> _key(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  try {
    await tester.sendKeyEvent(key);
  } finally {
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }
  await tester.pumpAndSettle();
}

Future<void> _tabToControl(
  WidgetTester tester,
  Finder control, {
  bool label = false,
}) async {
  expect(control, findsOneWidget);
  bool focused() =>
      label ? labelHasPrimaryFocus(control) : ownsPrimaryFocus(control);
  for (var i = 0; i < 30 && !focused(); i++) {
    await _key(tester, LogicalKeyboardKey.tab);
  }
  expect(focused(), isTrue, reason: 'Tab must reach $control');
}

Future<void> _expectPersonPanelTraversal(
  WidgetTester tester,
  Finder panel,
  L10n l10n,
) async {
  final labels = [l10n.renameContactMenuItem, l10n.personCreateCopyInvite];
  Finder action(String text) =>
      find.descendant(of: panel, matching: find.text(text));
  for (final label in labels) {
    expect(action(label), findsOneWidget);
  }
  expect(
    ownsPrimaryFocus(panel),
    isTrue,
    reason: 'Opening moves focus into the person panel',
  );
  final first = FocusManager.instance.primaryFocus;
  for (final backwards in [false, true]) {
    final visited = <String>[];
    for (var i = 0; i < 30; i++) {
      await _key(tester, LogicalKeyboardKey.tab, shift: backwards);
      expect(
        ownsPrimaryFocus(panel),
        isTrue,
        reason:
            '${backwards ? 'Shift+Tab' : 'Tab'} must stay inside the person panel',
      );
      for (final label in labels) {
        if (labelHasPrimaryFocus(action(label))) visited.add(label);
      }
      if (identical(FocusManager.instance.primaryFocus, first)) break;
    }
    expect(
      FocusManager.instance.primaryFocus,
      same(first),
      reason: 'Traversal must wrap to the first stop',
    );
    expect(visited, unorderedEquals(labels));
  }
}

Future<void> _withField(
  WidgetTester tester,
  Future<void> Function(_FieldHarness) body, {
  bool? enabled = true,
  ConstellationViewMode initialView = ConstellationViewMode.map,
  Locale locale = const Locale('en'),
  Map<String, String> contacts = const {},
  Offset? initialCameraCentre,
  int peopleAtViewportCentre = 0,
  bool withPlaceholder = false,
  bool webKeyboard = false,
  bool homeRail = false,
  Size desktopSize = const Size(1200, 900),
}) async {
  final sent = <WireSent>[];
  final mutations = <String>[];
  final server = _FieldServer(contacts);
  if (withPlaceholder) {
    server._people[_newPerson] = {'name': 'Анна'};
  }
  await withRemoteWire(
    {},
    sent,
    (remote) async {
      final sync = buildTestRealtimeSync();
      final tags = PeopleTagsCase(
        PeopleTagsRepository(remote),
        sync.case_,
        env: const Env(),
        logger: Logger.detached('AddPersonTagsTest'),
      );
      final getIt = GetIt.I
        ..pushNewScope(
          init: (scope) {
            scope
              ..registerSingleton<PeopleTagsCase>(tags)
              ..registerSingleton<PhantomRepositoryPort>(
                PhantomRepository(remote),
              );
          },
        );
      addTearDown(() async {
        await getIt.popScope();
        await tags.dispose();
        await sync.port.dispose();
      });
      await tags.load();
      expect(tags.tags.map((tag) => tag.name), unorderedEquals(_tags.keys));
      final field = _FieldHarness(
        sent,
        mutations,
        locale,
        ConstellationRepository(remote),
      );
      await field.mount(
        tester,
        enabled: enabled,
        initialView: initialView,
        webKeyboard: webKeyboard,
        homeRail: homeRail,
        desktopSize: desktopSize,
      );
      if (initialCameraCentre != null) {
        await _setCameraCentre(
          tester,
          field,
          initialCameraCentre,
          resetScale: peopleAtViewportCentre > 0,
        );
      }
      if (peopleAtViewportCentre > 0) {
        final centre = _cameraCentre(field)!;
        server.seedDefaultPins(
          count: peopleAtViewportCentre,
          preferred: (x: centre.dx, y: centre.dy),
          metrics: field.cubit.footprintMetricsForTest!,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await field.mount(tester, enabled: enabled, desktopSize: desktopSize);
        // The populated map fits to a different scale on mount. Match the
        // seed camera so the viewport centre uses the same scene transform.
        field.cubit.graphController.jumpToPosition(centre, resetScale: true);
        await tester.pump();
        expect(_cameraCentre(field), centre);
      }
      await body(field);
    },
    responseFor: server.respond,
    onOperation: (call, document) {
      if (RegExp(r'\bmutation\s').hasMatch(document)) {
        mutations.add(call.operationName);
      }
    },
  );
}

class _FieldHarness {
  _FieldHarness(this.sent, this.mutations, this.locale, this.repository);

  final List<String> mutations;
  late ConstellationComposerCubit composer;

  final List<WireSent> sent;
  final Locale locale;
  final ConstellationRepository repository;
  final presentation = ConstellationPresentationFrameHolder();
  late ConstellationCubit cubit;
  late ConstellationFieldStoreCase store;
  late FakeClockPort _clock;
  late FakeWakeUpPort _wakeUp;
  late TestRealtimeSyncPort _realtime;

  List<WireSent> _calls(String operation) =>
      sent.where((call) => call.operationName == operation).toList();
  List<WireSent> get creates => _calls('PhantomCreate');
  List<WireSent> get invites => _calls('PhantomInviteEnsure');
  List<WireSent> get tagWrites => _calls('PersonTagMembersApply');

  Future<void> mount(
    WidgetTester tester, {
    required bool? enabled,
    ConstellationViewMode initialView = ConstellationViewMode.map,
    bool webKeyboard = false,
    bool homeRail = false,
    Size desktopSize = const Size(1200, 900),
  }) async {
    final sync = buildTestRealtimeSync();
    _clock = FakeClockPort(_now);
    _wakeUp = FakeWakeUpPort();
    _realtime = sync.port;
    final account = _Account();
    final logger = Logger.detached('AddPersonFieldTest');
    final store = enabled == null
        ? ConstellationFieldStoreCase(
            repository,
            account,
            _clock,
            _wakeUp,
            sync.case_,
            env: const Env(),
            logger: logger,
          )
        : ConstellationFieldStoreCase(
            repository,
            account,
            _clock,
            _wakeUp,
            sync.case_,
            env: const Env(),
            logger: logger,
            phantomsEnabled: enabled,
          );
    this.store = store;
    final fieldCubit = ConstellationCubit(
      case_: store,
      viewer: _viewer,
      loadOnCreate: false,
      initialViewMode: initialView,
    );
    cubit = fieldCubit;
    addTearDown(() async {
      await fieldCubit.close();
      await store.dispose();
      await sync.port.dispose();
    });
    await tester.pump();
    await cubit.load();
    expect(cubit.state.loadError, isNull);
    expect(
      cubit.state.field,
      isNotNull,
      reason: 'the Field loaded its wire snapshot',
    );

    final phone = locale.languageCode == 'ru';
    if (phone) await usePhoneSurface(tester);
    final composer = this.composer = buildComposerHarnessComposer(
      eligible: const {},
    );
    addTearDown(composer.close);
    await pumpConstellationBody(
      tester,
      cubit,
      size: phone ? kPhoneSurface : desktopSize,
      locale: locale,
      shortcuts: webKeyboard
          ? const {
              ...webDefaultShortcuts,
              // In the browser the app gives the arrows to scrolling, not
              // directional focus. The menu must handle its own arrows.
              SingleActivator(LogicalKeyboardKey.arrowDown): ScrollIntent(
                direction: AxisDirection.down,
              ),
            }
          : null,
      presentationFrameHolder: presentation,
      wrapBody: (body) {
        final page = BlocProvider<ConstellationComposerCubit>.value(
          value: composer,
          child: ConstellationFieldSearchLayout(
            child: Scaffold(
              body: Column(
                children: [
                  ConstellationAppBarRow(
                    legendExpanded: false,
                    onToggleLegend: () {},
                  ),
                  Expanded(
                    // The Overview-only fixture deliberately never mounts a
                    // hidden graph, so no layout can seed a viewport.
                    child: initialView == ConstellationViewMode.overview
                        ? const FieldOverview()
                        : body,
                  ),
                ],
              ),
            ),
          ),
        );
        if (!homeRail) return page;
        return Scaffold(
          body: HomeRailLayout(
            selectedTabIndex: HomeTabSpec.forTab(HomeTab.constellation).index,
            onTabSelected: (_) {},
            badged: false,
            child: page,
          ),
        );
      },
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      _canvas,
      initialView == ConstellationViewMode.map ? findsOneWidget : findsNothing,
    );
  }

  Offset sceneAt(WidgetTester tester, Offset global) => cubit.graphController
      .viewportLocalToScene(global - tester.getTopLeft(_canvas));

  Future<void> deliverPersonChange(
    WidgetTester tester, {
    String id = _newPerson,
  }) async {
    // A successful create publishes a separate notification that prompts
    // open Fields to read again. Deliver it through the normal realtime seam.
    _realtime.emitChange(
      RealtimeEntityChange(
        kind: RealtimeEntityKind.phantom,
        aggregateId: id,
        operation: RealtimeOperation.insert,
        source: RealtimeChangeSource.serverInvalidation,
      ),
    );
    await tester.pump();
    const refreshWindow = Duration(seconds: 3);
    _clock.advance(refreshWindow);
    _wakeUp.elapse(refreshWindow);
    await tester.pumpAndSettle();
  }

  void expectCreatedAt(Offset scene, {String? emoji}) {
    expect(creates, hasLength(1));
    final variables = creates.single.variables;
    expect(variables['name'], 'Anna');
    if (emoji != null) expect(variables['emoji'], emoji);
    final position = variables['position'] as Map<String, Object?>;
    final expected = constellationPointToV1Anchor((x: scene.dx, y: scene.dy));
    expect(position['coordinateSpaceVersion'], expected.coordinateSpaceVersion);
    expect(position['xUnits'], closeTo(expected.xUnits, 0.01));
    expect(position['yUnits'], closeTo(expected.yUnits, 0.01));
  }

  void expectPersonOnMap(Offset scene, {String? emoji}) {
    final createIndex = sent.indexOf(creates.single);
    expect(
      sent.skip(createIndex + 1).map((call) => call.operationName),
      contains('ConstellationFieldFetch'),
      reason: 'the app refreshes the Field after the create response',
    );
    const graphId = 'fh:$_newPerson';
    expect(find.byKey(const ValueKey(graphId)), findsOneWidget);
    final node = cubit.graphController.nodes.singleWhere(
      (node) => node.graphNodeId == graphId,
    );
    expect(node.label, 'Anna');
    if (emoji != null) {
      expect(
        find.descendant(
          of: find.byKey(const ValueKey(graphId)),
          matching: find.text(emoji),
        ),
        findsOneWidget,
      );
    }
    expect(
      (cubit.graphController.getPositionForId(graphId) - scene).distance,
      lessThan(2),
    );
    final targets = cubit.state.field!.resolvedAnchorProjection.anchors.map(
      (anchor) => (anchor.target.kind.wireValue, anchor.target.id),
    );
    expect(targets, contains(('PHANTOM', _newPerson)));
  }
}

class _FieldServer {
  _FieldServer(this.contacts);

  final Map<String, String> contacts;
  final _people = <String, Map<String, dynamic>>{};
  final _linked = <String, String>{};
  final _invited = <String>{};
  final _memberTags = <String, Set<String>>{};

  void seedDefaultPins({
    required int count,
    required ConstellationPoint preferred,
    required ConstellationFootprintMetrics metrics,
  }) {
    const body = kConstellationDragPersonBodySize;
    final footprint = constellationNodeFootprint(
      kind: ConstellationFootprintKind.person,
      bodySize: body.width,
      hasAuthorChip: false,
      metrics: metrics,
    );
    final pins = <ConstellationPoint>[];
    for (var index = 0; index < count; index++) {
      final pin = constellationFindFreePin(
        preferred: preferred,
        bodySize: body,
        footprint: footprint,
        occupiedPositions: pins,
      );
      pins.add(pin);
      final anchor = constellationPointToV1Anchor(pin);
      _people[_createdPersonId(index)] = {
        'name': 'Человек ${index + 1}',
        'position': {
          'xUnits': anchor.xUnits,
          'yUnits': anchor.yUnits,
          'coordinateSpaceVersion': anchor.coordinateSpaceVersion,
        },
      };
    }
  }

  Future<Map<String, dynamic>> respond(WireSent call) async {
    switch (call.operationName) {
      case 'ConstellationFieldFetch':
      case 'ConstellationAnchorsFetch':
        return _snapshot();
      case 'PhantomCreate':
        final id = _createdPersonId(_people.length);
        _people[id] = call.variables;
        return {'phantomCreate': id};
      case 'PhantomInviteEnsure':
        final id = call.variables['id']! as String;
        expect(_people, contains(id));
        _invited.add(id);
        return {'phantomInviteEnsure': _code};
      case 'PhantomLink':
        final phantomId = call.variables['phantomId']! as String;
        final userId = call.variables['userId']! as String;
        expect(_people, contains(phantomId));
        expect(contacts, contains(userId));
        expect(_linked.values, isNot(contains(userId)));
        _linked[phantomId] = userId;
        return {'phantomLink': true};
      case 'PersonTags':
        return {
          'personTags': [
            for (final (index, tag) in _tags.entries.indexed)
              {
                '__typename': 'v2_PersonTag',
                'id': tag.value,
                'name': tag.key,
                'glyph': tag.key[0],
                'color': 2,
                'ord': index,
                'count': 0,
                'countOffField': 0,
              },
          ],
        };
      case 'PersonTagMemberships':
        return {'personTagMemberships': <Object?>[]};
      case 'PersonAutoTags':
        return {'personAutoTags': <Object?>[]};
      case 'PersonTagMembersApply':
        final ops = (call.variables['ops'] as List<Object?>)
            .cast<Map<String, Object?>>();
        for (final op in ops.where((op) => op['op'] == 'add')) {
          final id = op['personId']! as String;
          expect(_people, contains(id));
          _memberTags.putIfAbsent(id, () => {}).add(op['tagId']! as String);
        }
        return {'personTagMembersApply': true};
      default:
        throw StateError('Unexpected GraphQL operation ${call.operationName}');
    }
  }

  Map<String, dynamic> _snapshot() {
    final snapshot = constellationFieldWire(
      now: _now,
      viewerId: _viewer.id,
      contacts: contacts,
      phantoms: [
        for (final person in _people.entries)
          if (!_linked.containsKey(person.key))
            {
              '__typename': 'v2_ConstellationPhantom',
              'removalRequested': false,
              'id': person.key,
              'displayName': person.value['name'],
              'emoji': person.value['emoji'],
              'hasPrivateAvatar': false,
              'ownTagIds': _memberTags[person.key]?.toList() ?? <String>[],
              'pinState': 'pinned',
              'inviteState': _invited.contains(person.key) ? 'live' : 'none',
              'createdAt': _now.toIso8601String(),
            },
      ],
    );
    final field = snapshot['constellationField'] as Map<String, dynamic>;
    field['anchorProjection'] = {
      ...field['anchorProjection'] as Map<String, dynamic>,
      'revision': '${_people.length + _linked.length}',
      // The server transfers a placeholder's pin to an account with no pin.
      'anchors': [
        for (final (index, person) in _people.entries.indexed)
          if (person.value['position'] case final Map<String, dynamic> position)
            {
              '__typename': 'v2_ConstellationAnchor',
              'targetKind': _linked.containsKey(person.key)
                  ? 'PERSON'
                  : 'PHANTOM',
              'targetId': _linked[person.key] ?? person.key,
              ...position,
              'revision': '${index + 1}',
              'placedAt': _now.toIso8601String(),
            },
      ],
    };
    return snapshot;
  }
}

Finder get _enabledButtons => find.byWidgetPredicate(
  (widget) => widget is ButtonStyleButton && widget.onPressed != null,
);

_NavigationRecorder _recordNavigation() {
  final nav = _NavigationRecorder();
  GetIt.I.registerSingleton<AppNavigator>(nav);
  return nav;
}

class _NavigationRecorder implements AppNavigator {
  final calls = <Symbol>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation.memberName);
    return Future<void>.value();
  }
}
