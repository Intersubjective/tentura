@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:logging/logging.dart';
import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/attention/port/attention_repository_port.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/port/constellation_account_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/graph/ui/widget/adaptive_context_overlay.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../support/attention_case_factory.dart';
import '../../support/constellation_composer_screen_harness.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phantom_capacity_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Viewer');
const _privateId = 'PH0123456789ab';
const _privateName = 'Anna K.';
const _otherPrivateId = 'PH1234567890ab';
const _otherPrivateName = 'Mia R.';
const _memberId = 'Uanna00000001';
const _memberName = 'Anna Smith';
const _pickedId = 'Unora00000001';
const _pickedName = 'Nora Bell';
const _history = AttentionFeedDestinationId.history;
const _merge = 'phantomMerged';
const _joined = 'phantomJoined';
const _noticeMergeId = 'PM0123456789';
const _newerMergeId = 'PM9876543210';
const _undoNoticeMerge = {
  'operationName': 'PhantomUnmerge',
  'variables': {
    'phantomId': _privateId,
    'mergeId': _noticeMergeId,
    'confirmTrustLoss': false,
  },
};
const _unmerge = {
  'operationName': 'PhantomUnmerge',
  'variables': {'phantomId': _privateId, 'confirmTrustLoss': false},
};

final _now = DateTime.utc(2026, 11, 25, 12);
final _internalWords = RegExp('phantom|фантом', caseSensitive: false);
final _russian = RegExp('[А-Яа-яЁё]');
final _letters = RegExp('[A-Za-zА-Яа-яЁё]');

void main() {
  for (final confirm in [false, true]) {
    testWidgets(
      confirm
          ? 'Confirming Unlink detaches the person and updates the Field'
          : 'Cancelling Unlink leaves the person linked without sending a write',
      (tester) async {
        const locale = 'ru';
        await _withScreen(tester, locale, (field, cubit) async {
          await _selectFieldPerson(tester, cubit, _memberId, _memberName);
          final unlink = _inPanel(_unlink(locale));
          expect(unlink, findsOneWidget);
          await tester.ensureVisible(unlink);
          expect(field.writes, isEmpty);
          final readsBefore = field.sent
              .where(
                (call) => call.operationName == 'ConstellationFieldFetch',
              )
              .length;

          await tester.tap(unlink.hitTestable());
          await tester.pumpAndSettle();
          final dialog = find.byType(TenturaConfirmDialog);
          expect(dialog, findsOneWidget, reason: 'Unlink must ask first');
          expect(field.writes, isEmpty, reason: 'The dialog is still open');
          final dialogContext = tester.element(dialog);
          final copy = L10n.of(dialogContext)!;
          final materialCopy = MaterialLocalizations.of(dialogContext);
          final cancelAction = find.descendant(
            of: dialog,
            matching: find.text(copy.buttonCancel),
          );
          final confirmAction = find.descendant(
            of: dialog,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Text &&
                  (widget.data == copy.personLinkUnlink ||
                      widget.data == materialCopy.okButtonLabel),
            ),
          );
          expect(cancelAction.hitTestable(), findsOneWidget);
          expect(confirmAction.hitTestable(), findsOneWidget);

          await tester.tap(confirm ? confirmAction : cancelAction);
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
          expect(tester.takeException(), isNull);
          if (confirm) {
            expect(field.writes, [_unmerge]);
            expect(
              field.sent
                  .where(
                    (call) => call.operationName == 'ConstellationFieldFetch',
                  )
                  .length,
              greaterThan(readsBefore),
            );
            await _selectFieldPerson(tester, cubit, _memberId, _memberName);
            expect(unlink, findsNothing);
          } else {
            expect(field.writes, isEmpty);
            expect(_inPanel(_text(_memberName)), findsWidgets);
            expect(unlink.hitTestable(), findsOneWidget);
          }
        }, merged: true);
      },
    );
  }

  testWidgets(
    'the Russian joined card says Связать and opens the person picker',
    (tester) async {
      await _withScreen(tester, 'ru', (field, _) async {
        await field.deliver(tester, _joined);
        final l10n = lookupL10n(const Locale('ru'));
        final headline = find.text(
          l10n.personLinkJoined(_privateName),
          findRichText: true,
        );
        expect(headline, findsOneWidget);
        final techCards = find
            .ancestor(of: headline, matching: find.byType(TenturaTechCard))
            .evaluate()
            .length;
        final card = find.ancestor(
          of: headline,
          matching: find.byWidgetPredicate(
            (w) => w is TenturaTechCard || w is Card,
          ),
        );
        expect(card, findsOneWidget);
        final action = find.descendant(
          of: card,
          matching: find.text('Связать'),
        );
        expect(action, findsOneWidget);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(find.text(l10n.personPanelPickExisting), findsOneWidget);
        expect(field.writes, isEmpty);
        expect(tester.takeException(), isNull);
        expect(techCards, 1, reason: 'The joined notice uses a TechCard');
      });
    },
  );

  testWidgets(
    'dismissing a joined card leaves the other card and both people',
    (tester) async {
      await _withScreen(tester, 'ru', (field, cubit) async {
        field.includeSecondJoinedCard = true;
        await field.deliver(tester, _joined);
        final l10n = lookupL10n(const Locale('ru'));
        final anna = find.text(l10n.personLinkJoined(_privateName));
        final mia = find.text(l10n.personLinkJoined(_otherPrivateName));
        expect(anna, findsOneWidget);
        expect(mia, findsOneWidget);
        final techCards = [
          for (final headline in [anna, mia])
            ...find
                .ancestor(of: headline, matching: find.byType(TenturaTechCard))
                .evaluate(),
        ];
        final materialCardCounts = [
          for (final headline in [anna, mia])
            find
                .ancestor(of: headline, matching: find.byType(Card))
                .evaluate()
                .length,
        ];
        final card = find
            .ancestor(
              of: anna,
              matching: find.byWidgetPredicate(
                (w) => w is TenturaTechCard || w is Card,
              ),
            )
            .first;
        final dismiss = find.descendant(
          of: card,
          matching: find.byWidgetPredicate(
            (widget) => switch (widget) {
              Tooltip(:final message) =>
                message == l10n.buttonDismiss ||
                    message == l10n.attentionEventDismiss,
              Text(:final data) =>
                data == l10n.buttonDismiss ||
                    data == l10n.attentionEventDismiss,
              _ => false,
            },
          ),
        );
        expect(dismiss, findsOneWidget);
        await tester.ensureVisible(dismiss);
        await tester.tap(dismiss);
        await tester.pumpAndSettle();
        expect(anna, findsNothing);
        expect(mia, findsOneWidget);
        expect(field.seenReceiptIds, {'Njoined000001'});

        await field.deliver(tester, _joined);
        expect(anna, findsNothing);
        expect(mia, findsOneWidget);

        await field.reopen(tester);
        expect(anna, findsNothing);
        expect(mia, findsOneWidget);
        expect(
          cubit.state.field?.phantoms.map((person) => person.id),
          unorderedEquals([_privateId, _otherPrivateId]),
        );
        expect(field.writes, isEmpty);
        expect(tester.takeException(), isNull);
        expect(techCards, hasLength(2));
        expect(techCards.toSet(), hasLength(2));
        expect(materialCardCounts, [0, 0]);
      });
    },
  );

  group('Keeping a person linked when the map is full', () {
    for (final locale in ['en', 'ru']) {
      for (final undo in [true, false]) {
        testWidgets(
          '${undo ? 'Undo' : 'Unlink'} shows the capacity message and keeps the link ($locale)',
          (tester) async {
            await _withScreen(
              tester,
              locale,
              (field, cubit) async {
                final unlink = _inPanel(_unlink(locale));
                await _selectFieldPerson(tester, cubit, _memberId, _memberName);
                expect(unlink, findsOneWidget);
                if (undo) {
                  await field.deliver(
                    tester,
                    _merge,
                    displayName: _privateName,
                  );
                }
                final action = undo ? _expectNamedUndo(tester, locale) : unlink;
                expect(field.writes, isEmpty);
                await tester.ensureVisible(action);
                await tester.tap(action.hitTestable());
                await tester.pumpAndSettle();

                if (!undo) await _confirmUnlink(tester, locale);
                expect(field.writes, [
                  if (undo) _undoNoticeMerge else _unmerge,
                ]);
                expect(field.mergedUserId, _memberId);
                expect(unlink, findsOneWidget);
                expectFullCapacityMessage(
                  tester,
                  find.descendant(
                    of: _snack,
                    matching: _text(privatePersonLimitMessage(locale)),
                  ),
                );
              },
              merged: true,
              atCapacity: true,
            );
          },
        );
      }
    }
  });

  group('Field actions for private people who join Tentura', () {
    testWidgets(
      'Undo on an older merge notice shows an error and keeps the newer link',
      (tester) async {
        const locale = 'ru';
        await _withScreen(tester, locale, (field, cubit) async {
          await field.deliver(tester, _merge);
          final undo = _expectNamedUndo(tester, locale);

          // The owner has already linked the same entry to another account.
          field
            ..mergedUserId = _pickedId
            ..currentMergeId = _newerMergeId;
          await cubit.refreshAfterPhantomWrite();
          await _selectFieldPerson(tester, cubit, _pickedId, _pickedName);
          final unlink = _inPanel(_unlink(locale));
          expect(unlink, findsOneWidget);
          expect(undo, findsOneWidget);

          await tester.tap(undo);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            {
              'requests': field.writes,
              'error shown': _text(
                _catalog(locale)['errorGenericAction']!,
              ).evaluate().isNotEmpty,
              'newer link still shown': unlink.evaluate().isNotEmpty,
            },
            {
              'requests': [_undoNoticeMerge],
              'error shown': true,
              'newer link still shown': true,
            },
          );
        });
      },
    );

    for (final locale in ['en', 'ru']) {
      testWidgets(
        'the merge snackbar names the person and Undo sends its merge ID once ($locale)',
        (
          tester,
        ) async {
          await _withScreen(tester, locale, (field, _) async {
            expect(_snack, findsNothing);
            await field.deliver(tester, _merge);
            final undo = _expectNamedUndo(tester, locale);
            expect(field.writes, isEmpty);
            await tester.tap(undo);
            await tester.pumpAndSettle();
            expect(field.writes, [_undoNoticeMerge]);
            expect(tester.takeException(), isNull);
          });
        },
      );

      testWidgets(
        'the owner sees the linked account name from the live Field notice with Undo ($locale)',
        (tester) async {
          await _withScreen(tester, locale, (field, _) async {
            expect(_snack, findsNothing);
            await field.deliver(
              tester,
              _merge,
              displayName: _privateName,
              // Deliberately differs from the name in the cached Field
              // peer: only the GraphQL receipt supplies the new name.
              linkedDisplayName: 'Anna Jones',
              destination: AttentionFeedDestinationId.fieldPersonLinks,
            );
            expect(_snack, findsOneWidget);
            final message = _textWithin(tester, _snack).toList();
            final undo = find.descendant(
              of: _snack,
              matching: _text(locale == 'en' ? 'Undo' : 'Отменить'),
            );
            expect(undo.hitTestable(), findsOneWidget);
            expect(field.writes, isEmpty);
            await tester.tap(undo);
            await tester.pumpAndSettle();
            expect(field.writes, [_undoNoticeMerge]);
            expect(tester.takeException(), isNull);

            expect(
              message,
              contains(
                matches(
                  locale == 'en'
                      ? RegExp(r'Anna K\.[”"]? is now [“"]?Anna Jones')
                      : RegExp(r'Anna K\..*(?:теперь|стал[аи]?).*Anna Jones'),
                ),
              ),
            );
            expect(message.join(' '), isNot(contains(_memberName)));
            expect(message.join(' '), isNot(matches(_internalWords)));
          }, phone: true);
        },
      );

      testWidgets(
        'the merged person panel offers Unlink to its owner ($locale)',
        (
          tester,
        ) async {
          await _withScreen(tester, locale, (field, cubit) async {
            await _openPanel(tester, 'fh:$_otherPrivateId', _otherPrivateName);
            final status = _catalog(locale)['constellationPhantomStatus']!;
            expect(
              status,
              locale == 'en' ? 'Not on Tentura yet' : 'Ещё не в Тентуре',
            );
            expect(_inPanel(_text(status)), findsOneWidget);
            expect(_inPanel(_unlink(locale)), findsNothing);
            final close = _catalog(locale)['buttonClose']!;
            await tester.tap(_inPanel(find.byTooltip(close)));
            await tester.pumpAndSettle();

            await _selectFieldPerson(tester, cubit, _pickedId, _pickedName);
            expect(_inPanel(_unlink(locale)), findsNothing);
            await _selectFieldPerson(tester, cubit, _memberId, _memberName);
            final action = _inPanel(_unlink(locale));
            expect(
              action,
              findsOneWidget,
              reason: 'The viewer owns the active merge for this account',
            );
            _expectCatalogCopy(locale, _visibleText(tester, action));
            _expectPublicWording(tester, _panel);
            expect(field.writes, isEmpty);
            await tester.ensureVisible(action);
            await tester.tap(action);
            await tester.pumpAndSettle();
            await _confirmUnlink(tester, locale);
            expect(field.writes, [_unmerge]);
            expect(tester.takeException(), isNull);
          }, merged: true);
        },
      );

      testWidgets(
        'the joined card opens the Field picker for the invited person ($locale)',
        (
          tester,
        ) async {
          await _withScreen(tester, locale, (field, _) async {
            final headline = find.textContaining(
              locale == 'en'
                  ? RegExp(
                      r'Anna K\.[”"»]? joined Tentura\s*[—–-]\s*link\?',
                      caseSensitive: false,
                    )
                  : RegExp(r'Anna K\..*Тентур.*\?', caseSensitive: false),
              findRichText: true,
            );
            expect(headline, findsNothing);
            await field.deliver(tester, _joined);
            expect(headline, findsOneWidget);
            final headlineCopy = _visibleText(tester, headline);
            _expectCatalogCopy(locale, headlineCopy, name: _privateName);
            expect(field.writes, isEmpty);

            final linkLabel = _catalog(locale)['personLinkChoose']!;
            final action = find
                .widgetWithText(TextButton, linkLabel)
                .hitTestable();
            expect(action, findsOneWidget);
            for (final label in _textWithin(tester, action)) {
              if (label != headlineCopy && _letters.hasMatch(label)) {
                _expectCatalogCopy(locale, label);
              }
            }
            await tester.tap(action);
            await tester.pumpAndSettle();
            final pickerTitle = _catalog(locale)['personPanelPickExisting']!;
            expect(_text(pickerTitle), findsOneWidget);
            expect(
              field.writes,
              isEmpty,
              reason: 'Opening the picker must not link the event recipient',
            );

            final otherPerson = find.descendant(
              of: find.byType(ListTile),
              matching: _text(_pickedName),
            );
            expect(otherPerson, findsOneWidget);
            await tester.tap(otherPerson);
            await tester.pumpAndSettle();
            expect(field.writes, [
              {
                'operationName': 'PhantomLink',
                'variables': {'phantomId': _privateId, 'userId': _pickedId},
              },
            ]);
            expect(tester.takeException(), isNull);
          });
        },
      );
    }

    testWidgets(
      'closing the merge snackbar keeps the link and replay never opens it again',
      (
        tester,
      ) async {
        await _withScreen(tester, 'en', (field, _) async {
          expect(_snack, findsNothing);
          await field.deliver(tester, _merge);
          _expectNamedUndo(tester, 'en');
          await field.deliver(tester, _merge);
          expect(_snack, findsOneWidget);

          ScaffoldMessenger.of(tester.element(_snack)).hideCurrentSnackBar();
          await tester.pumpAndSettle();
          expect(_snack, findsNothing);
          expect(field.writes, isEmpty);

          await field.deliver(tester, _merge);
          expect(_snack, findsNothing);
          expect(field.writes, isEmpty);
          expect(tester.takeException(), isNull);
        });
      },
    );
  });
}

Finder get _snack => find.byType(SnackBar);
Finder get _panel => find.byType(AdaptiveContextOverlay);
Finder _text(String copy) => find.text(copy, findRichText: true);
Finder _inPanel(Finder matching) =>
    find.descendant(of: _panel, matching: matching);
Finder _node(String id) => find.byKey(TestIds.key(TestIds.graphNode(id)));

Finder _expectNamedUndo(WidgetTester tester, String locale) {
  expect(_snack, findsOneWidget);
  final message = find.descendant(
    of: _snack,
    matching: find.textContaining(_privateName, findRichText: true),
  );
  expect(message, findsOneWidget);
  _expectCatalogCopy(locale, _visibleText(tester, message), name: _privateName);
  final undo = find.descendant(
    of: _snack,
    matching: find.byType(SnackBarAction),
  );
  expect(undo, findsOneWidget);
  final label = tester.widget<SnackBarAction>(undo).label;
  expect(label.toLowerCase(), locale == 'en' ? 'undo' : 'отменить');
  _expectCatalogCopy(locale, label);
  _expectPublicWording(tester, _snack);
  return _text(label).hitTestable();
}

Future<void> _openPanel(WidgetTester tester, String id, String name) async {
  expect(_node(id), findsOneWidget);
  await tester.tap(_node(id));
  await tester.pumpAndSettle();
  expect(_inPanel(_text(name)), findsWidgets);
  expect(tester.takeException(), isNull);
}

Future<void> _selectFieldPerson(
  WidgetTester tester,
  ConstellationCubit cubit,
  String id,
  String name,
) async {
  // Open the same panel as a graph selection regardless of the phone camera.
  expect(_node(id), findsOneWidget);
  cubit.selectPerson(id);
  await tester.pumpAndSettle();
  expect(_inPanel(_text(name)), findsWidgets);
  expect(tester.takeException(), isNull);
}

Future<void> _confirmUnlink(WidgetTester tester, String locale) async {
  final l10n = lookupL10n(Locale(locale));
  final confirm = find.descendant(
    of: find.byType(TenturaConfirmDialog),
    matching: find.text(l10n.personLinkUnlink),
  );
  expect(confirm.hitTestable(), findsOneWidget);
  await tester.tap(confirm);
  await tester.pumpAndSettle();
}

Finder _unlink(String locale) {
  if (locale == 'en') {
    return find.textContaining(
      RegExp(r'^unlink$', caseSensitive: false),
      findRichText: true,
    );
  }
  final en = _catalog('en');
  final ru = _catalog('ru');
  final labels = {
    for (final key in en.keys)
      if (en[key]!.toLowerCase() == 'unlink' && ru.containsKey(key)) ru[key]!,
  };
  return find.textContaining(
    RegExp(
      labels.isEmpty
          ? r'(?!)'
          : '^(${labels.map(RegExp.escape).join('|')})'
                r'$',
      caseSensitive: false,
    ),
    findRichText: true,
  );
}

String _visibleText(WidgetTester tester, Finder finder) {
  final widget = tester.widget(finder);
  return switch (widget) {
    Text() => widget.data ?? widget.textSpan!.toPlainText(),
    RichText() => widget.text.toPlainText(),
    _ => throw StateError('Expected a visible text label'),
  };
}

Iterable<String> _textWithin(WidgetTester tester, Finder parent) => tester
    .widgetList<RichText>(
      find.descendant(of: parent, matching: find.byType(RichText)),
    )
    .map((label) => label.text.toPlainText());

void _expectPublicWording(WidgetTester tester, Finder parent) {
  expect(_textWithin(tester, parent).join(' '), isNot(matches(_internalWords)));
}

Map<String, String> _catalog(String locale) {
  final entries =
      jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
          as Map<String, Object?>;
  return {
    for (final MapEntry(:key, :value) in entries.entries)
      if (!key.startsWith('@') && value is String) key: value,
  };
}

void _expectCatalogCopy(String locale, String shown, {String? name}) {
  final displayedLocale = _catalog(locale);
  final en = _catalog('en');
  final ru = _catalog('ru');
  final parameter = RegExp(r'\{\w+\}');
  final matchingKeys = displayedLocale.keys.where((key) {
    final template = displayedLocale[key]!;
    final rendered = name == null
        ? template
        : template.replaceAll(parameter, name);
    return rendered.toLowerCase() == shown.toLowerCase() &&
        (name == null ||
            (parameter.hasMatch(en[key] ?? '') &&
                parameter.hasMatch(ru[key] ?? '')));
  });
  expect(
    matchingKeys,
    isNotEmpty,
    reason: 'Displayed copy comes from its locale catalog',
  );
  expect(
    matchingKeys.where((key) {
      final english = en[key];
      final russian = ru[key];
      return english != null &&
          russian != null &&
          !_internalWords.hasMatch(english) &&
          !_internalWords.hasMatch(russian) &&
          _russian.hasMatch(russian);
    }),
    isNotEmpty,
    reason: 'The same key supplies English and Russian user-facing copy',
  );
  expect(shown, isNot(matches(_internalWords)));
}

class _Account implements AttentionAccountPort, ConstellationAccountPort {
  @override
  Stream<String> get currentAccountChanges => Stream.value(_viewer.id);
}

Future<void> _withScreen(
  WidgetTester tester,
  String locale,
  Future<void> Function(_OwnerWire field, ConstellationCubit cubit) exercise, {
  bool merged = false,
  bool atCapacity = false,
  bool phone = false,
}) async {
  final wire = _OwnerWire(merged: merged, atCapacity: atCapacity);
  final compact = phone || locale == 'ru';
  final size = compact ? kPhoneSurface : const Size(1200, 900);
  if (compact) {
    await usePhoneSurface(tester);
  } else {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }
  await withRemoteWire(
    {},
    wire.sent,
    (remote) async {
      final realtime = buildTestRealtimeSync();
      final attentionRepository = AttentionRepository(remote);
      final attention = buildAttentionCase(
        repository: attentionRepository,
        accounts: _Account(),
        realtimeSyncCase: realtime.case_,
      );
      wire
        ..attention = attention
        ..realtime = realtime.port;
      final store = ConstellationFieldStoreCase(
        ConstellationRepository(remote),
        _Account(),
        FakeClockPort(_now),
        FakeWakeUpPort(),
        realtime.case_,
        env: const Env(),
        logger: Logger.detached('OwnerLinkFieldTest'),
        phantomsEnabled: true,
      );
      final cubit = ConstellationCubit(
        case_: store,
        viewer: _viewer,
        loadOnCreate: false,
      );
      final effects = FakeUiEffectPort();
      final getIt = GetIt.I
        ..pushNewScope(
          init: (scope) {
            scope
              ..registerSingleton<Logger>(Logger.detached('OwnerLinkActions'))
              ..registerSingleton<AttentionCase>(attention)
              ..registerSingleton<AttentionRepositoryPort>(attentionRepository)
              ..registerSingleton<PhantomRepositoryPort>(
                PhantomRepository(remote),
              );
          },
        );
      addTearDown(() async {
        await cubit.close();
        await store.dispose();
        await attention.dispose();
        await realtime.port.dispose();
        await getIt.popScope();
      });

      await cubit.load().timeout(const Duration(seconds: 4));
      expect(cubit.state.loadError, isNull);
      expect(
        wire.sent.map((call) => call.operationName),
        contains('ConstellationFieldFetch'),
      );
      Future<void> mount() => tester.pumpPeopleTagsWidget(
        MaterialApp(
          locale: Locale(locale),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          scaffoldMessengerKey: snackbarKey,
          home: MediaQuery(
            data: MediaQueryData(size: size, disableAnimations: true),
            child: TenturaResponsiveScope(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<ConstellationCubit>.value(value: cubit),
                  BlocProvider(create: (_) => ConstellationSelectionCubit()),
                  BlocProvider(create: (_) => HomeTabReselectCubit()),
                  BlocProvider<GraphPersonContextCubit>(
                    create: (_) => ComposerHarnessContextCubit(),
                  ),
                  BlocProvider(create: (_) => ScreenCubit(effects)),
                ],
                child: UiEffectHandler(
                  effects: effects,
                  child: const ConstellationScreen(),
                ),
              ),
            ),
          ),
        ),
      );
      wire.reopen = (tester) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await mount();
        await tester.pumpAndSettle();
      };
      await mount();
      try {
        attention.attachFeedSession(_history);
        await tester.pumpAndSettle();
        expect(find.byType(ConstellationScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
        await exercise(wire, cubit);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    responseFor: wire.respond,
    errorFor: wire.errorFor,
    selectResponse: _selectMergeFact,
  );
}

Map<String, dynamic> _selectMergeFact(String query, Map<String, dynamic> data) {
  final field = data['constellationField'];
  if (field is! Map<String, dynamic>) return data;
  final operation = parseString(
    query,
  ).definitions.whereType<OperationDefinitionNode>().single;
  final snapshot = operation.selectionSet.selections
      .whereType<FieldNode>()
      .singleWhere((node) => node.name.value == 'constellationField');
  final asksForMerge = snapshot.selectionSet!.selections
      .whereType<FieldNode>()
      .where((node) => node.name.value == 'peers')
      .any(
        (node) => node.selectionSet!.selections.whereType<FieldNode>().any(
          (peer) => peer.name.value == 'mergedPhantomId',
        ),
      );
  if (asksForMerge) return data;
  return {
    ...data,
    'constellationField': {
      ...field,
      'peers': [
        for (final peer in field['peers'] as List<Map<String, dynamic>>)
          {...peer}..remove('mergedPhantomId'),
      ],
    },
  };
}

class _OwnerWire {
  _OwnerWire({required bool merged, required bool atCapacity})
    : mergedUserId = merged ? _memberId : null,
      _otherPrivatePeople = {
        _otherPrivateId: _otherPrivateName,
        if (atCapacity)
          for (var index = 1; index < privatePersonLimit; index++)
            'PH${index.toString().padLeft(12, '0')}': 'Person $index',
      };

  final Map<String, String> _otherPrivatePeople;

  late final AttentionCase attention;
  late final TestRealtimeSyncPort realtime;
  final sent = <WireSent>[];
  String? mergedUserId;
  String? currentMergeId;
  String? eventType;
  String? eventDisplayName;
  String? eventLinkedDisplayName;
  bool includeSecondJoinedCard = false;
  final seenReceiptIds = <String>{};
  late final Future<void> Function(WidgetTester tester) reopen;

  List<Map<String, Object?>> get writes => [
    for (final call in sent)
      if (call.operationName.startsWith('Phantom'))
        {'operationName': call.operationName, 'variables': call.variables},
  ];

  Future<void> deliver(
    WidgetTester tester,
    String event, {
    String? displayName,
    String? linkedDisplayName,
    String destination = _history,
  }) async {
    if (event == _merge && eventType != event) {
      mergedUserId = _memberId;
      currentMergeId = _noticeMergeId;
    }
    eventType = event;
    eventDisplayName = displayName;
    eventLinkedDisplayName = linkedDisplayName;
    final previousReads = sent
        .where((call) => call.operationName == 'AttentionFeed')
        .length;
    final key = _sourceKey(event);
    final previousPage = attention.feedSession(destination);
    realtime.emitChange(
      const RealtimeEntityChange(
        kind: RealtimeEntityKind.notification,
        aggregateId: 'Uviewer000001',
        operation: RealtimeOperation.insert,
        source: RealtimeChangeSource.serverInvalidation,
      ),
    );
    var session = attention.feedSession(destination);
    for (
      var frame = 0;
      frame < 20 && identical(session, previousPage);
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
      session = attention.feedSession(destination);
    }
    expect(
      sent.where((call) => call.operationName == 'AttentionFeed').length,
      greaterThan(previousReads),
    );
    expect(
      session,
      isNot(same(previousPage)),
      reason: 'The event reached the live feed',
    );
    expect(session.headRefreshError, isNull);
    final rows = session.pages[AttentionView.all]!.items;
    expect(
      rows.singleWhere((row) => row.sourceEventKey == key).targetEntityId,
      _privateId,
    );
    await tester.pumpAndSettle();
  }

  Future<Map<String, dynamic>> respond(WireSent call) async {
    switch (call.operationName) {
      case 'AttentionSurfaceSummary':
        return {
          'attentionSurfaceSummary': {
            '__typename': 'v2_AttentionSurfaceSummary',
            'unreadTotal': 0,
            'needsYouTotal': 0,
            'myDeskDot': false,
            'myDeskCount': 0,
            'forYouDot': false,
            'forYouSweepEligible': false,
            'forYouReceiptSweepEligible': false,
          },
        };
      case 'AttentionFeed':
        final event = eventType;
        return {
          'attentionFeed': {
            '__typename': 'v2_AttentionFeed',
            'summary': {
              '__typename': 'v2_AttentionSummary',
              'unreadTotal': event == null ? 0 : 1,
              'needsYouTotal': 0,
            },
            'page': {
              '__typename': 'v2_AttentionPage',
              'items': [
                if (event != null &&
                    (eventLinkedDisplayName == null ||
                        call.variables['surface'] == 'fieldPersonLinks'))
                  _eventRow(event),
                if (event == _joined && includeSecondJoinedCard)
                  _eventRow(_joined, second: true),
              ],
            },
          },
        };
      case 'AttentionMarkSeen':
        if (includeSecondJoinedCard) {
          final ids = (call.variables['ids'] as List<Object?>?)
              ?.whereType<String>();
          if (ids != null) seenReceiptIds.addAll(ids);
        }
        return {'attentionMarkSeen': 1};
      case 'PhantomHiddenEntries':
        return {'phantomHiddenEntries': const <Object?>[]};
      case 'ConstellationFieldFetch':
      case 'ConstellationAnchorsFetch':
        return _field();
      case 'PhantomUnmerge':
        if (call.variables['phantomId'] == _privateId) {
          mergedUserId = null;
          currentMergeId = null;
        }
        return {'phantomUnmerge': true};
      case 'PhantomLink':
        if (call.variables['phantomId'] == _privateId) {
          mergedUserId = call.variables['userId'] as String;
        }
        return {'phantomLink': true};
      default:
        throw StateError('Unexpected GraphQL operation ${call.operationName}');
    }
  }

  Map<String, dynamic>? errorFor(WireSent call) {
    if (call.operationName != 'PhantomUnmerge') return null;
    final requestedMerge = call.variables['mergeId'];
    if (requestedMerge != null && requestedMerge != currentMergeId) {
      return wireCodeError(1002);
    }
    if (mergedUserId != null &&
        _otherPrivatePeople.length >= privatePersonLimit) {
      return privatePersonLimitError();
    }
    return null;
  }

  String _sourceKey(String event) =>
      event == _merge ? '$_merge:$_noticeMergeId' : '$_joined:PJ0123456789';

  // Proposed in-app projection of the persisted owner occurrence. The feed
  // operation and receipt envelope already exist. The event-specific payload
  // keeps the source event key and ids recorded by the merge repository.
  Map<String, dynamic> _eventRow(String event, {bool second = false}) {
    final id = second
        ? 'Njoined000002'
        : event == _merge
        ? 'Nmerge0000001'
        : 'Njoined000001';
    final phantom = second ? _otherPrivateId : _privateId;
    return {
      '__typename': 'v2_AttentionReceipt',
      'id': id,
      'sourceEventKey': second ? '$_joined:PJ0123456790' : _sourceKey(event),
      'seenAt': seenReceiptIds.contains(id) ? _now.toIso8601String() : null,
      'kind': 'coordinationChanged',
      'category': 'connections',
      'priority': 'normal',
      'title': '',
      'body': '',
      'actionUrl': '',
      'createdAt': _now.toIso8601String(),
      'collapsedCount': 1,
      'actorUserId': _viewer.id,
      'targetEntityId': phantom,
      'presentationKey': event == _merge
          ? 'person_link_merged'
          : 'person_link_joined',
      'presentationPayloadJson': jsonEncode({
        'targetEntityId': phantom,
        if (event == _merge) 'mergeId': _noticeMergeId else 'userId': _memberId,
        'displayName': ?eventDisplayName,
        'linkedDisplayName': ?eventLinkedDisplayName,
      }),
      'requiresAction': false,
      'surface': 'activity',
      'itemKind': 'receipt',
      'eventsPreview': <Object?>[],
    };
  }

  Map<String, dynamic> _field() => {
    '__typename': 'query_root',
    'constellationField': {
      '__typename': 'v2_ConstellationField',
      'context': '',
      'loadedAt': _now.toIso8601String(),
      'peersCapped': false,
      'requestsCapped': false,
      'directContactIds': [_memberId, _pickedId],
      'peers': [
        for (final (id, name) in [
          (_memberId, _memberName),
          (_pickedId, _pickedName),
        ])
          _peer(
            id,
            name,
            mergedPhantomId: mergedUserId == id ? _privateId : null,
          ),
      ],
      'edges': [
        for (final id in [_memberId, _pickedId])
          {
            '__typename': 'v2_ConstellationEdge',
            'src': _viewer.id,
            'dst': id,
            'tier': 1,
          },
      ],
      'requests': <Object?>[],
      'posts': <Object?>[],
      'memberWebs': <Object?>[],
      'linkHints': <Object?>[],
      'phantoms': [
        if (mergedUserId == null) _privatePerson(_privateId, _privateName),
        for (final entry in _otherPrivatePeople.entries)
          _privatePerson(entry.key, entry.value),
      ],
      'anchorProjection': {
        '__typename': 'v2_ConstellationAnchorProjection',
        'revision': '0',
        'anchors': <Object?>[],
        'pinnedPeers': <Object?>[],
        'pinnedRequests': <Object?>[],
        'supportPeers': <Object?>[],
        'supportEdges': <Object?>[],
        'serverFilteredBeaconIds': <String>[],
        'serverFilteredBeaconCount': 0,
      },
    },
  };

  Map<String, dynamic> _peer(
    String id,
    String name, {
    String? mergedPhantomId,
  }) => {
    '__typename': 'v2_ConstellationPeer',
    'id': id,
    'displayName': name,
    'contactOnly': false,
    'presence': 'visible',
    'bondContexts': <Object?>[],
    'isNew': false,
    // Proposed nullable owner-only read fact for a person's current merge.
    'mergedPhantomId': mergedPhantomId,
  };

  Map<String, dynamic> _privatePerson(String id, String name) => {
    '__typename': 'v2_ConstellationPhantom',
    'removalRequested': false,
    'id': id,
    'displayName': name,
    'hasPrivateAvatar': false,
    'ownTagIds': <String>[],
    'inviteState': 'none',
    'createdAt': _now.subtract(const Duration(days: 20)).toIso8601String(),
  };
}
