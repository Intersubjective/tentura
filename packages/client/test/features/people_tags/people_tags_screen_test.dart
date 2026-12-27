import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/port/people_tags_repository_port.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/screen/people_tags_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/people_tags_screen_wire_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/mock_stack_router_scope.dart';
import '../../support/settings_list_fakes.dart';

const _tagA = PersonTag(
  id: 'Ta',
  name: 'Neighbours',
  glyph: 'N',
  color: 0,
  ord: 1,
  count: 3,
  countOffField: 1,
);
const _tagB = PersonTag(
  id: 'Tb',
  name: 'Climbers',
  glyph: 'C',
  color: 1,
  ord: 2,
  count: 2,
);
const _tagC = PersonTag(
  id: 'Tc',
  name: 'Cooks',
  glyph: 'K',
  color: 2,
  ord: 3,
  count: 5,
);

const _autoKind = 1;

Key _rowMenu(String tagId) => Key('people-tags-row-menu-$tagId');
Key _moveUp(String tagId) => Key('people-tags-move-up-$tagId');
Key _moveDown(String tagId) => Key('people-tags-move-down-$tagId');
Key _delete(String tagId) => Key('people-tags-delete-$tagId');
Key _autoSwitch(int kind) => Key('people-tags-auto-switch-$kind');

final class _FakePeopleTagsRepository implements PeopleTagsRepositoryPort {
  List<PersonTag> tagList = [_tagA, _tagB, _tagC];
  List<PersonTagMembers> memberships = const [];
  List<PersonAutoTag> autoList = const [
    PersonAutoTag(kind: _autoKind, count: 4, showInFilters: false),
  ];

  final updates = <({String id, int? ord})>[];
  final deletedIds = <String>[];
  final restoredTagIds = <String>[];
  final prefCalls = <({int kind, bool showInFilters})>[];

  @override
  Future<List<PersonTag>> personTags() async => tagList;

  @override
  Future<List<PersonTagMembers>> personTagMemberships() async => memberships;

  @override
  Future<List<PersonAutoTag>> personAutoTags() async => autoList;

  @override
  Future<PersonTagSuggestionState> personTagSuggestionState() async =>
      const PersonTagSuggestionState(canSuggest: true, disabled: false);

  @override
  Future<PersonTag> personTagUpdate({
    required String id,
    required String clientOpId,
    String? name,
    String? glyph,
    int? color,
    int? ord,
  }) async {
    updates.add((id: id, ord: ord));
    final tag = tagList.firstWhere((t) => t.id == id);
    if (ord != null) {
      // Server semantics: the tag takes position `ord`, the rest close up.
      final others = [
        for (final t in tagList)
          if (t.id != id) t,
      ]..insert(ord.clamp(1, tagList.length) - 1, tag);
      tagList = [
        for (var i = 0; i < others.length; i++) others[i].copyWith(ord: i + 1),
      ];
    }
    return tagList.firstWhere((t) => t.id == id);
  }

  @override
  Future<PersonTagSnapshot> personTagDelete({
    required String id,
    required String clientOpId,
  }) async {
    deletedIds.add(id);
    final tag = tagList.firstWhere((t) => t.id == id);
    tagList = [
      for (final t in tagList)
        if (t.id != id) t,
    ];
    return PersonTagSnapshot(
      tag: tag,
      members: const [
        PersonTagSnapshotMember(
          kind: PersonTagSnapshotMemberKind.person,
          id: 'Uann',
          source: 0,
          membershipId: '0691052e-2cab-4a7f-bb1b-74e3d09e116c',
        ),
      ],
    );
  }

  @override
  Future<PersonTag> personTagRestore({
    required PersonTagSnapshot snapshot,
    required String clientOpId,
  }) async {
    restoredTagIds.add(snapshot.tag.id);
    tagList = [...tagList, snapshot.tag]
      ..sort((a, b) => a.ord.compareTo(b.ord));
    return snapshot.tag;
  }

  @override
  Future<PersonAutoTag> personAutoTagPrefSet({
    required int kind,
    required bool showInFilters,
  }) async {
    prefCalls.add((kind: kind, showInFilters: showInFilters));
    return PersonAutoTag(kind: kind, count: 4, showInFilters: showInFilters);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  group('load states', _loadStateTests);

  late _FakePeopleTagsRepository repository;
  late TestRealtimeSyncPort realtimePort;
  late PeopleTagsCase peopleTags;

  Future<void> pumpScreen(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    Size surfaceSize = const Size(900, 1400),
  }) async {
    await tester.binding.setSurfaceSize(surfaceSize);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: wrapWithMockStackRouter(
          const TenturaResponsiveScope(child: PeopleTagsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pickRowAction(
    WidgetTester tester,
    String tagId,
    Key action,
  ) async {
    await tester.tap(find.byKey(_rowMenu(tagId)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(action));
    await tester.pumpAndSettle();
  }

  List<String> tagNamesInOrder(WidgetTester tester) {
    const names = ['Neighbours', 'Climbers', 'Cooks'];
    final shown = [
      for (final n in names)
        if (find.text(n).evaluate().isNotEmpty) n,
    ];
    shown.sort(
      (a, b) => tester
          .getTopLeft(find.text(a))
          .dy
          .compareTo(tester.getTopLeft(find.text(b)).dy),
    );
    return shown;
  }

  group('people tags screen', () {
    setUp(() async {
      repository = _FakePeopleTagsRepository();
      final realtime = buildTestRealtimeSync();
      realtimePort = realtime.port;
      peopleTags = PeopleTagsCase(
        repository,
        realtime.case_,
        env: const Env(),
        logger: Logger('test'),
      );
      await peopleTags.load();
      registerSettingsListFakes();
      GetIt.I
        ..registerSingleton<PeopleTagsRepositoryPort>(repository)
        ..registerSingleton<PeopleTagsCase>(peopleTags);
    });

    tearDown(() async {
      await GetIt.I.reset();
      await peopleTags.dispose();
      await realtimePort.dispose();
    });

    testWidgets('lists own tags in order with their counts', (tester) async {
      await pumpScreen(tester);

      expect(tagNamesInOrder(tester), ['Neighbours', 'Climbers', 'Cooks']);
      expect(find.text('3'), findsWidgets);
      expect(find.textContaining('1 off the field'), findsOneWidget);
    });

    testWidgets('moving a tag up by menu sends one update with its new ord', (
      tester,
    ) async {
      await pumpScreen(tester);

      await pickRowAction(tester, 'Tb', _moveUp('Tb'));

      expect(repository.updates, hasLength(1));
      expect(repository.updates.single.id, 'Tb');
      expect(repository.updates.single.ord, 1);
      expect(tagNamesInOrder(tester), ['Climbers', 'Neighbours', 'Cooks']);
    });

    testWidgets('moving a tag down by menu sends one update with its new ord', (
      tester,
    ) async {
      await pumpScreen(tester);

      await pickRowAction(tester, 'Tb', _moveDown('Tb'));

      expect(repository.updates, hasLength(1));
      expect(repository.updates.single.id, 'Tb');
      expect(repository.updates.single.ord, 3);
      expect(tagNamesInOrder(tester), ['Neighbours', 'Cooks', 'Climbers']);
    });

    testWidgets('the first tag cannot move up and the last cannot move down', (
      tester,
    ) async {
      await pumpScreen(tester);

      await tester.tap(find.byKey(_rowMenu('Ta')));
      await tester.pumpAndSettle();
      expect(find.byKey(_moveUp('Ta')), findsNothing);
      expect(find.byKey(_moveDown('Ta')), findsOneWidget);
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(_rowMenu('Tc')));
      await tester.pumpAndSettle();
      expect(find.byKey(_moveDown('Tc')), findsNothing);
      expect(find.byKey(_moveUp('Tc')), findsOneWidget);
    });

    for (final locale in const [Locale('en'), Locale('ru')]) {
      testWidgets(
        'tag deletion confirms the member count and preserves Undo (${locale.languageCode})',
        (tester) async {
          final l10n = lookupL10n(locale);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = kPhoneSurface;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          repository.memberships = const [
            PersonTagMembers(tagId: 'Tb', personIds: ['Uann', 'Ubob']),
          ];
          await pumpScreen(tester, locale: locale, surfaceSize: kPhoneSurface);
          await pickRowAction(tester, 'Tb', _delete('Tb'));

          final dialog = find.bySubtype<AlertDialog>();
          expect(
            dialog,
            findsOneWidget,
            reason: 'Deleting a populated tag first asks for confirmation.',
          );
          final countCopy = locale.languageCode == 'ru'
              ? RegExp(
                  r'\b2\s+(человек|участник|пользовател)',
                  caseSensitive: false,
                )
              : RegExp(
                  r'\b2\s+(members?|people|persons?|users?)\b',
                  caseSensitive: false,
                );
          expect(
            find.descendant(
              of: dialog,
              matching: find.textContaining(countCopy, findRichText: true),
            ),
            findsOneWidget,
          );
          expect(repository.deletedIds, isEmpty);
          expect(find.byType(SnackBarAction), findsNothing);

          await tester.tap(
            find.descendant(of: dialog, matching: find.text(l10n.buttonCancel)),
          );
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
          expect(repository.deletedIds, isEmpty);
          expect(find.text('Climbers'), findsOneWidget);

          await pickRowAction(tester, 'Tb', _delete('Tb'));
          await tester.tap(
            find.descendant(of: dialog, matching: find.byType(FilledButton)),
          );
          await tester.pumpAndSettle();
          expect(repository.deletedIds, ['Tb']);
          expect(find.text('Climbers'), findsNothing);
          final undo = find.widgetWithText(SnackBarAction, l10n.peopleTagsUndo);
          expect(undo, findsOneWidget);

          await tester.tap(undo);
          await tester.pumpAndSettle();
          expect(repository.restoredTagIds, ['Tb']);
          expect(find.text('Climbers'), findsOneWidget);
          expect(tagNamesInOrder(tester), ['Neighbours', 'Climbers', 'Cooks']);
        },
      );
    }

    testWidgets('lists automatic tags with a Show in filters switch', (
      tester,
    ) async {
      await pumpScreen(tester);

      final tile = tester.widget<Switch>(find.byKey(_autoSwitch(_autoKind)));
      expect(tile.value, isFalse);
    });

    testWidgets('toggling Show in filters calls the pref setter', (
      tester,
    ) async {
      await pumpScreen(tester);

      await tester.tap(find.byKey(_autoSwitch(_autoKind)));
      await tester.pumpAndSettle();

      expect(repository.prefCalls, [(kind: _autoKind, showInFilters: true)]);
    });

    testWidgets('shows no untagged counter, only the counts of listed tags', (
      tester,
    ) async {
      await pumpScreen(tester);

      final untaggedWording = RegExp(
        r'untagged|not tagged|no tags?\b|without (a )?tags?|unsorted',
        caseSensitive: false,
      );
      expect(find.textContaining(untaggedWording), findsNothing);

      // Every bare number on the screen is the count of a listed tag.
      final listed = {'3', '2', '5', '4'};
      final numbers = [
        for (final t in tester.widgetList<Text>(find.byType(Text)))
          if (RegExp(r'^\d+$').hasMatch(t.data ?? '')) t.data!,
      ];
      expect(numbers, isNotEmpty);
      expect(numbers.toSet().difference(listed), isEmpty);
    });

    testWidgets('1280×800 EN: tag list and Suggest tags, no footer (#897)', (
      tester,
    ) async {
      await pumpScreen(tester, surfaceSize: const Size(1280, 800));
      final l10n = lookupL10n(const Locale('en'));

      expect(find.text('Neighbours'), findsOneWidget);
      expect(find.text(l10n.peopleTagsSuggestEnable), findsOneWidget);
      expect(
        find.byKey(const Key('people-tags-suggestions-switch')),
        findsOneWidget,
      );
      expect(find.textContaining('Only you see'), findsNothing);
      expect(find.textContaining('видите только вы'), findsNothing);
    });

    testWidgets('375×667 RU: Suggest tags is last row, no footer (#897)', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await pumpScreen(tester, locale: const Locale('ru'));
      final l10n = lookupL10n(const Locale('ru'));

      expect(find.text('Neighbours'), findsOneWidget);
      expect(find.text(l10n.peopleTagsSuggestEnable), findsOneWidget);
      expect(
        find.byKey(const Key('people-tags-suggestions-switch')),
        findsOneWidget,
      );
      expect(find.textContaining('Only you see'), findsNothing);
      expect(find.textContaining('видите только вы'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

void _loadStateTests() {
  final error = PeopleTagsScreenWireFixture.error;
  final retry = PeopleTagsScreenWireFixture.retry;
  final empty = PeopleTagsScreenWireFixture.empty;
  final header = PeopleTagsScreenWireFixture.ownHeader;
  final rows = PeopleTagsScreenWireFixture.ownRows;

  Future<void> start(
    WidgetTester tester,
    PeopleTagsScreenWireFixture fixture,
  ) async {
    await usePhoneSurface(tester);
    await fixture.pumpScreen(tester);
    expect(fixture.tagReads, 1);
  }

  void expectLoadedRowsAfterSecondRead(
    WidgetTester tester,
    PeopleTagsScreenWireFixture fixture,
  ) {
    expect(fixture.tagReads, 2);
    expect(error, findsNothing);
    expect(empty, findsNothing);
    expect(header, findsOneWidget);
    for (final name in PeopleTagsScreenWireFixture.names) {
      expect(find.text(name), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  }

  testWidgets('a pending first read shows progress without loaded content', (
    tester,
  ) async {
    final gate = Completer<void>();
    final fixture = PeopleTagsScreenWireFixture()..tagsGate = gate.future;
    await fixture.run(tester, () async {
      try {
        await start(tester, fixture);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(error, findsNothing);
        expect(empty, findsNothing);
        expect(rows, findsNothing);
        expect(header, findsNothing, reason: 'the loaded list is not ready');
        expect(find.text('Предлагать теги'), findsNothing);
        expect(find.text(PeopleTagsScreenWireFixture.addLabel), findsNothing);
      } finally {
        gate.complete();
        await tester.pumpAndSettle();
      }
      expect(header, findsOneWidget);
      expect(rows, findsNWidgets(2));
    });
  });

  testWidgets('a failed first read fits a Russian phone and offers Retry', (
    tester,
  ) async {
    final fixture = PeopleTagsScreenWireFixture()..rejectTags = true;
    await fixture.run(tester, () async {
      await start(tester, fixture);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(rows, findsNothing);
      expect(empty, findsNothing);
      expect(error, findsOneWidget);
      expect(retry.hitTestable(), findsOneWidget);
    });
  });

  testWidgets('Retry makes one new read and replaces the error with rows', (
    tester,
  ) async {
    final fixture = PeopleTagsScreenWireFixture()..rejectTags = true;
    await fixture.run(tester, () async {
      await start(tester, fixture);
      await tester.pump(const Duration(milliseconds: 400));
      fixture.rejectTags = false;
      expect(retry.hitTestable(), findsOneWidget);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expectLoadedRowsAfterSecondRead(tester, fixture);
    });
  });

  testWidgets('a reconnect recovers from initial failure without a tap', (
    tester,
  ) async {
    final fixture = PeopleTagsScreenWireFixture()..rejectTags = true;
    await fixture.run(tester, () async {
      await start(tester, fixture);
      await tester.pump(const Duration(milliseconds: 400));
      fixture.rejectTags = false;
      fixture.realtime.emitCatchUp();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expectLoadedRowsAfterSecondRead(tester, fixture);
    });
  });

  testWidgets('a reconnect shares the Retry read already in flight', (
    tester,
  ) async {
    final gate = Completer<void>();
    final fixture = PeopleTagsScreenWireFixture()..rejectTags = true;
    await fixture.run(tester, () async {
      try {
        await start(tester, fixture);
        await tester.pump(const Duration(milliseconds: 400));
        expect(retry.hitTestable(), findsOneWidget);
        fixture
          ..rejectTags = false
          ..tagsGate = gate.future;
        await tester.tap(retry);
        await tester.pump();
        expect(fixture.tagReads, 2, reason: 'Retry has started');
        fixture.realtime.emitCatchUp();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(fixture.tagReads, 2, reason: 'the pending read is reused');
      } finally {
        gate.complete();
        await tester.pumpAndSettle();
      }
      expectLoadedRowsAfterSecondRead(tester, fixture);
    });
  });

  testWidgets(
    'an invalidation that fails to refresh leaves both loaded rows visible',
    (tester) async {
      final fixture = PeopleTagsScreenWireFixture();
      await fixture.run(tester, () async {
        await start(tester, fixture);
        await tester.pumpAndSettle();
        expect(rows, findsNWidgets(2));
        fixture.rejectTags = true;
        fixture.realtime.emitChange(
          const RealtimeEntityChange(
            kind: RealtimeEntityKind.personTag,
            aggregateId: 'Ta',
            operation: RealtimeOperation.update,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expectLoadedRowsAfterSecondRead(tester, fixture);
      });
    },
  );

  testWidgets(
    'the empty list offers Add tag and saving replaces it with a row',
    (tester) async {
      final fixture = PeopleTagsScreenWireFixture()..tags = [];
      await fixture.run(tester, () async {
        await start(tester, fixture);
        await tester.pumpAndSettle();
        expect(error, findsNothing);
        expect(rows, findsNothing);
        expect(header, findsOneWidget);
        expect(empty, findsOneWidget);
        expect(
          tester.getTopLeft(empty).dy,
          greaterThan(tester.getTopLeft(header).dy),
        );
        final add = find
            .text(PeopleTagsScreenWireFixture.addLabel)
            .hitTestable();
        expect(add, findsOneWidget);
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('tag-editor-name')),
          PeopleTagsScreenWireFixture.createdName,
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('tag-editor-save')).hitTestable(),
        );
        await tester.pumpAndSettle();
        expect(fixture.tagCreates, hasLength(1));
        expect(
          fixture.tagCreates.single.variables['name'],
          PeopleTagsScreenWireFixture.createdName,
        );
        expect(
          find.text(PeopleTagsScreenWireFixture.createdName),
          findsOneWidget,
        );
        expect(rows, findsOneWidget);
        expect(empty, findsNothing);
        expect(tester.takeException(), isNull);
      });
    },
  );
}
