import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_hide_repository.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_hidden_item.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/port/constellation_field_hide_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_hidden_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_filter_bar.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/date_format.dart';

import '../../../support/constellation_store_fixture.dart';
import '../../../support/field_sheet_checks.dart';
import '../../../support/people_tags_widget_harness.dart';
import '../../../support/phone_surface.dart';
import '../../../support/remote_wire_harness.dart';
import '../fixtures/constellation_case_builders.dart';
import '../../../support/routed_test_app.dart';

final class _RecordingHidePort implements ConstellationFieldHidePort {
  final unhideCalls = <({int targetKind, String targetId})>[];
  List<ConstellationFieldHiddenItem> hiddenItems = const [];

  @override
  Future<void> hide({
    required int targetKind,
    required String targetId,
    String? duration,
  }) async {}

  @override
  Future<void> unhide({
    required int targetKind,
    required String targetId,
  }) async {
    hiddenItems = hiddenItems.where((row) => row.targetId != targetId).toList();
    unhideCalls.add((targetKind: targetKind, targetId: targetId));
  }

  @override
  Future<List<ConstellationFieldHiddenItem>> fetchHiddenItems({
    String? cursor,
  }) async => hiddenItems;
}

ConstellationField _singleRequestField({required String requestId}) {
  return ConstellationField(
    loadedAt: DateTime.utc(2026, 11, 5),
    context: '',
    peers: const [
      ConstellationPerson(id: 'ego', displayName: 'Ego'),
      ConstellationPerson(id: 'am', displayName: 'Alex'),
    ],
    edges: const [
      ConstellationTrustEdgeEntity(src: 'ego', dst: 'am', tier: 1),
    ],
    directContactIds: const ['am'],
    requests: [
      ConstellationRequest(
        id: requestId,
        authorId: 'am',
        title: 'Need help moving boxes',
        status: 0,
      ),
    ],
  );
}

final class _StubFieldRepo implements ConstellationRepositoryPort {
  _StubFieldRepo(this.field);
  final ConstellationField field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => field;
}

Future<ConstellationCubit> _cubitWithHide({
  required ConstellationField field,
  required _RecordingHidePort port,
}) async {
  final fixture = ConstellationStoreFixture(
    _StubFieldRepo(field),
    accountId: 'ego',
  );
  final hideCase = buildTestFieldHideCase(
    port,
    fixture.store,
  );
  final cubit = ConstellationCubit(
    case_: fixture.store,
    viewer: const Profile(id: 'ego', displayName: 'Ego'),
    fieldHideCase: hideCase,
  );
  await cubit.stream.firstWhere(
    (s) => s.status is StateIsSuccess && s.field != null,
  );
  return cubit;
}

Future<void> _pumpFilterBar(
  WidgetTester tester,
  ConstellationCubit cubit, {
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpPeopleTagsWidget(
    routedTestApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: BlocProvider.value(
          value: cubit,
          child: const Scaffold(
            body: SingleChildScrollView(
              child: ConstellationFilterBar(),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() {
    if (!GetIt.I.isRegistered<Logger>()) {
      GetIt.I.registerSingleton<Logger>(Logger('hidden-by-you-test'));
    }
  });

  tearDown(() async {
    if (GetIt.I.isRegistered<Logger>()) {
      await GetIt.I.unregister<Logger>();
    }
  });

  group('Field hidden sheet from Field filters', () {
    testWidgets('RU: remaining time and count update on an open sheet', (
      tester,
    ) async {
      await useFieldSheetPhone(tester);
      final clock = tester.binding.clock;
      final expiry = clock.now().add(const Duration(minutes: 2, seconds: 30));
      await withHiddenField(
        tester,
        (_) async => {
          'fieldHiddenItems': [
            if (clock.now().isBefore(expiry))
              {
                ...hiddenFieldRow(0),
                'expiresAt': expiry.toUtc().toIso8601String(),
              },
            hiddenFieldRow(1),
          ],
        },
        (sent) async {
          await tester.pumpAndSettle();
          expect(find.textContaining('Осталось 2 минуты'), findsOneWidget);
          await tester.pump(const Duration(minutes: 1));
          expect(find.textContaining('Осталась 1 минута'), findsOneWidget);
          await tester.pump(const Duration(minutes: 2));
          await tester.pumpAndSettle();
          expect(find.text('Borrow a drill'), findsNothing);
          expect(find.text('Post 1'), findsOneWidget);
          Navigator.of(tester.element(find.text('Post 1'))).pop();
          await tester.pumpAndSettle();
          expect(find.text('Скрыто вами (1)'), findsOneWidget);
          expect(sent.where((r) => r.operationName == 'FieldUnhide'), isEmpty);
        },
        locale: const Locale('ru'),
        now: clock.now,
      );
    });

    for (final message in [
      null,
      'Something went wrong. Please try again.',
      'Nothing hidden by you',
    ]) {
      testWidgets('shows ${message ?? 'centered progress'} without item rows', (
        tester,
      ) async {
        final pending = Completer<Map<String, dynamic>>();
        await useFieldSheetPhone(tester);
        await withHiddenField(tester, (request) => pending.future, (
          sent,
        ) async {
          if (message != null) {
            if (message == 'Nothing hidden by you') {
              pending.complete({'fieldHiddenItems': <Object>[]});
            } else {
              pending.completeError(StateError('Hidden items unavailable'));
            }
            await tester.pumpAndSettle();
          }
          expectHiddenSheetState(tester, message);
          if (!pending.isCompleted) {
            pending.complete({'fieldHiddenItems': <Object>[]});
            // Deliver the released fetch before withRemoteWire closes the
            // remote; a fetch still in flight at close keeps its 15 s request
            // timeout armed past the test.
            await tester.pump();
          }
          expect(
            sheetPart('FieldHiddenItemsSheetFrame', topBottomSheet),
            findsOneWidget,
          );
        });
      });
    }

    testWidgets('a previous-year date fits the Russian row at large text', (
      tester,
    ) async {
      await useFieldSheetPhone(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const locale = Locale('ru');
      final hidden = DateTime.utc(_hiddenDate.year - 1, 11, 3);
      await withHiddenField(
        tester,
        (_) async => {
          'fieldHiddenItems': [
            {...hiddenFieldRow(0), 'hiddenAt': hidden.toIso8601String()},
          ],
        },
        (_) async {
          await tester.pumpAndSettle();
          final date = find.textContaining('${hidden.year}');
          expect(date, findsOneWidget);
          expect(
            tester.renderObject<RenderParagraph>(date).didExceedMaxLines,
            isFalse,
          );
          final card = find.ancestor(of: date, matching: find.byType(Card));
          final bounds = tester.getRect(date);
          expect(bounds.intersect(tester.getRect(card)), bounds);
          expect(tester.takeException(), isNull);
        },
        locale: locale,
      );
    });

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        'shows dated Request and Post rows and restores only the chosen item (${locale.languageCode})',
        (tester) async {
          await exerciseHiddenFieldRows(tester, locale: locale);
        },
      );
    }
  });

  group('Field hidden-items filter', () {
    testWidgets('filter row absent when count is zero', (tester) async {
      final port = _RecordingHidePort();
      final cubit = await _cubitWithHide(
        field: _singleRequestField(requestId: 'req-0'),
        port: port,
      );
      addTearDown(cubit.close);

      await _pumpFilterBar(tester, cubit);

      expect(find.text('Hidden by you (0)'), findsNothing);
      expect(
        find.byKey(TestIds.key(TestIds.constellationHiddenByYouRow)),
        findsNothing,
      );
    });

    testWidgets('filter row shows Hidden by you (3) when count is three', (
      tester,
    ) async {
      final port = _RecordingHidePort()
        ..hiddenItems = List.generate(
          3,
          (index) => ConstellationFieldHiddenItem(
            targetKind: ConstellationFieldTargetKind.request,
            targetId: 'hid-$index',
            title: 'Hidden $index',
            authorId: 'am',
            hiddenAt: DateTime.utc(2026, 11, index + 1),
          ),
        );
      final cubit = await _cubitWithHide(
        field: _singleRequestField(requestId: 'req-3'),
        port: port,
      );
      addTearDown(cubit.close);

      await _pumpFilterBar(tester, cubit);

      expect(find.text('Hidden by you (3)'), findsOneWidget);
    });

    testWidgets('hidden list renders items from fieldHiddenItems', (
      tester,
    ) async {
      final port = _RecordingHidePort()
        ..hiddenItems = [
          ConstellationFieldHiddenItem(
            targetKind: ConstellationFieldTargetKind.request,
            targetId: 'hid-1',
            title: 'First hidden',
            authorId: 'am',
            hiddenAt: DateTime.utc(2026, 11, 1),
          ),
          ConstellationFieldHiddenItem(
            targetKind: ConstellationFieldTargetKind.post,
            targetId: 'hid-2',
            title: 'Second hidden',
            authorId: 'am',
            hiddenAt: DateTime.utc(2026, 11, 2),
          ),
        ];
      final cubit = await _cubitWithHide(
        field: _singleRequestField(requestId: 'req-list'),
        port: port,
      );
      addTearDown(cubit.close);

      await tester.pumpPeopleTagsWidget(
        routedTestApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: BlocProvider.value(
              value: cubit,
              child: const Scaffold(
                body: ConstellationFieldHiddenSheetBody(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('First hidden'), findsOneWidget);
      expect(find.text('Second hidden'), findsOneWidget);
      expect(find.text('Alex'), findsNWidgets(2));
    });

    testWidgets('Show sends fieldUnhide, removes row, restores Field store', (
      tester,
    ) async {
      const requestId = 'req-show-1';
      final field = _singleRequestField(requestId: requestId);
      final port = _RecordingHidePort()
        ..hiddenItems = [
          ConstellationFieldHiddenItem(
            targetKind: ConstellationFieldTargetKind.request,
            targetId: requestId,
            title: 'Need help moving boxes',
            authorId: 'am',
            hiddenAt: DateTime.utc(2026, 11, 3),
          ),
        ];
      final cubit = await _cubitWithHide(field: field, port: port);
      addTearDown(cubit.close);

      await cubit.fieldHideCase!.ensureLoaded();
      await tester.pump();
      expect(cubit.state.field!.requests, isEmpty);

      await tester.pumpPeopleTagsWidget(
        routedTestApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: BlocProvider.value(
              value: cubit,
              child: const Scaffold(
                body: ConstellationFieldHiddenSheetBody(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(
        find.byKey(TestIds.key(TestIds.constellationHiddenByYouShow)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(port.unhideCalls, hasLength(1));
      expect(port.unhideCalls.single.targetId, requestId);
      expect(find.text('Need help moving boxes'), findsNothing);
      expect(cubit.state.field!.requests.single.id, requestId);
    });

    testWidgets('RU phone filter row has no overflow at 375x667', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final port = _RecordingHidePort()
        ..hiddenItems = List.generate(
          3,
          (index) => ConstellationFieldHiddenItem(
            targetKind: ConstellationFieldTargetKind.request,
            targetId: 'ru-hid-$index',
            title: 'Hidden $index',
            authorId: 'am',
            hiddenAt: DateTime.utc(2026, 11, index + 1),
          ),
        );
      final cubit = await _cubitWithHide(
        field: _singleRequestField(requestId: 'req-ru'),
        port: port,
      );
      addTearDown(cubit.close);

      await _pumpFilterBar(tester, cubit, locale: const Locale('ru'));
      await tester.pump();

      expect(find.text('Скрыто вами (3)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

// These bounds cover a same-year date; older dates also display the year.
final _hiddenDate = DateTime.utc(DateTime.now().year, 11, 3);

Map<String, dynamic> hiddenFieldRow(int index) => {
  '__typename': 'v2_FieldHiddenItem',
  'targetKind': index == 0 ? 0 : 1,
  'targetId': 'hidden-$index',
  'title': index == 0 ? 'Borrow a drill' : 'Post $index',
  'authorId': 'am',
  'hiddenAt': _hiddenDate.subtract(Duration(days: index)).toIso8601String(),
};

Future<void> withHiddenField(
  WidgetTester tester,
  Future<Map<String, dynamic>> Function(WireSent) respond,
  Future<void> Function(List<WireSent>) exercise, {
  Locale locale = const Locale('en'),
  DateTime Function()? now,
  Future<void> Function(WidgetTester, Finder)? tapEntry,
}) async {
  if (!GetIt.I.isRegistered<Logger>()) {
    GetIt.I.registerSingleton<Logger>(Logger('hidden Field sheets'));
    addTearDown(() async => GetIt.I.unregister<Logger>());
  }
  final seen = <WireSent>[];
  var opened = false;
  await withRemoteWire(
    {},
    seen,
    (remote) async {
      final fixture = ConstellationStoreFixture(
        _StubFieldRepo(_singleRequestField(requestId: 'hidden-0')),
        now: now,
        accountId: 'ego',
      );
      final cubit = ConstellationCubit(
        case_: fixture.store,
        viewer: const Profile(id: 'ego', displayName: 'Ego'),
        fieldHideCase: buildTestFieldHideCase(
          ConstellationFieldHideRepository(remote),
          fixture.store,
        ),
        loadOnCreate: false,
      );
      addTearDown(cubit.close);
      await cubit.load();
      await _pumpFilterBar(tester, cubit, locale: locale);
      final entry = find.byKey(
        TestIds.key(TestIds.constellationHiddenByYouRow),
      );
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      opened = true;
      await (tapEntry ?? _tap)(tester, entry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.descendant(
          of: topBottomSheet,
          matching: find.text(lookupL10n(locale).constellationHiddenByYouTitle),
        ),
        findsOneWidget,
      );
      await exercise(seen);
      cubit.fieldHideCase!.dispose();
    },
    responseFor: (request) => opened
        ? respond(request)
        : Future.value({
            'fieldHiddenItems': [hiddenFieldRow(0), hiddenFieldRow(1)],
          }),
  );
}

Future<void> _tap(WidgetTester tester, Finder target) => tester.tap(target);

Future<void> exerciseHiddenFieldRows(
  WidgetTester tester, {
  required Locale locale,
  int rowIndex = 0,
  Future<void> Function(WidgetTester, Finder)? tapAction,
}) async {
  await useFieldSheetPhone(tester);
  const titles = ['Borrow a drill', 'Post 1'];
  final selected = titles[rowIndex];
  final sibling = titles[1 - rowIndex];
  final unhide = Completer<Map<String, dynamic>>();
  await withHiddenField(
    tester,
    (request) async => switch (request.operationName) {
      'FieldHiddenItems' => {
        'fieldHiddenItems': [
          for (var i = 0; i < 2; i++)
            if (!unhide.isCompleted || i != rowIndex) hiddenFieldRow(i),
        ],
      },
      'FieldUnhide' => await unhide.future,
      _ => throw StateError('Unexpected operation: ${request.operationName}'),
    },
    (sent) async {
      await tester.pumpAndSettle();
      final l10n = lookupL10n(locale);
      final actions = find.byKey(
        TestIds.key(TestIds.constellationHiddenByYouShow),
      );
      final cards = find.descendant(
        of: topBottomSheet,
        matching: find.byType(Card),
      );
      expect(cards, findsNWidgets(2));
      final frameCount = sheetPart(
        'FieldHiddenItemsSheetFrame',
        topBottomSheet,
      ).evaluate().length;
      final rowCount = sheetPart(
        'HiddenItemRow',
        topBottomSheet,
      ).evaluate().length;
      for (final (index, title) in titles.indexed) {
        final row = find.ancestor(of: find.text(title), matching: cards);
        expect(
          find.descendant(of: row, matching: find.text('Alex')),
          findsOneWidget,
        );
        final date = dateFormatDay(
          _hiddenDate.subtract(Duration(days: index)),
          locale: l10n.localeName,
        );
        expect(
          find.descendant(
            of: row,
            matching: find.text(
              index == 0
                  ? '${l10n.constellationHiddenByYouHiddenOn(date)} · ${l10n.hideRequestForever}'
                  : l10n.constellationHiddenByYouHiddenOn(date),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row,
            matching: find.text(
              index == 0
                  ? l10n.constellationShowAgain
                  : l10n.constellationHiddenByYouShow,
            ),
          ),
          findsOneWidget,
        );
      }
      final tonal = [
        for (var index = 0; index < 2; index++)
          hasTonalColors(tester, actions.at(index)),
      ];
      if (locale.languageCode == 'ru') {
        expect(
          tester.getRect(cards.first).contains(tester.getCenter(actions.first)),
          isTrue,
        );
        expect(tester.getSize(actions.first).height, greaterThanOrEqualTo(48));
      }
      await (tapAction ?? _tap)(tester, actions.at(rowIndex));
      await tester.pump();
      expect(
        sent
            .where((request) => request.operationName == 'FieldUnhide')
            .single
            .variables,
        {'targetId': 'hidden-$rowIndex', 'targetKind': rowIndex},
      );
      expect(find.text(selected), findsOneWidget);
      unhide.complete({'fieldUnhide': true});
      await tester.pumpAndSettle();
      expect(find.text(selected), findsNothing);
      expect(find.text(sibling), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(
        [frameCount, rowCount, ...tonal],
        [1, 2, true, true],
        reason: 'One shared frame, one shared row per entry, and tonal actions',
      );
    },
    locale: locale,
    tapEntry: tapAction,
  );
}
