import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/components/person_tag_chip.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/constellation_consts.dart';
import 'package:tentura/features/constellation/domain/constellation_filters.dart';
import 'package:tentura/features/constellation/domain/constellation_tag_filter.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_filter_bar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_row.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_text_view.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_tag_lens_body_harness.dart';
import '../../support/field_sheet_checks.dart' show useFieldSheetPhone;
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_field_test_harness.dart';

const _contacts = {'ann': 'Ann', 'bob': 'Bob', 'cid': 'Cid', 'dan': 'Dan'};
const _request = 'request-dan';
const _post = 'post-dan';
const _tags = [
  PersonTag(id: 'a', name: 'Neighbours', glyph: 'N', color: 0, ord: 0),
  PersonTag(id: 'b', name: 'Gardeners', glyph: 'G', color: 1, ord: 1),
  PersonTag(id: 'c', name: 'Cyclists', glyph: 'C', color: 2, ord: 2),
  PersonTag(id: 'd', name: 'Readers', glyph: 'R', color: 3, ord: 3),
];
const _members = [
  PersonTagMembers(tagId: 'a', personIds: ['ann', 'bob']),
  PersonTagMembers(tagId: 'b', personIds: ['bob', 'cid']),
  PersonTagMembers(tagId: 'c', personIds: ['ann']),
  PersonTagMembers(tagId: 'd', personIds: ['cid']),
];
const _empty = Key('constellation.text.empty');

Map<String, dynamic> _wireField({
  required bool peersCapped,
  required bool exceedRenderBudget,
}) {
  final now = DateTime.now().toUtc();
  final indirect = <String, String>{
    if (exceedRenderBudget)
      for (var i = 0; i <= constellationRenderPeerCap(); i++)
        'indirect-$i': 'Indirect $i',
  };
  final wire = constellationFieldWire(
    now: now,
    viewerId: tagLensHarnessEgo.id,
    phantoms: const [],
    contacts: {..._contacts, ...indirect},
  );
  final data = Map<String, dynamic>.of(
    wire['constellationField'] as Map<String, dynamic>,
  );
  wire['constellationField'] = data;
  for (final edge in (data['edges'] as List).cast<Map<String, dynamic>>()) {
    if (indirect.containsKey(edge['dst'])) edge['src'] = 'ann';
  }
  data.addAll({
    'directContactIds': _contacts.keys.toList(),
    'peersCapped': peersCapped,
    'requests': [
      {
        '__typename': 'v2_ConstellationRequest',
        'id': _request,
        'authorId': 'dan',
        'title': 'Borrow tools',
        'status': 0,
        'needs': ['tools'],
        'lastActivityAt': now.toIso8601String(),
        'hasCoordinates': false,
        'isMine': false,
        'viewerHasActiveHelpOffer': false,
        'viewerIsRoomParticipant': false,
        'viewerHasForwardEdge': false,
        'helpOfferCount': 0,
        'coverSource': 0,
        'has_unread': false,
      },
    ],
    'posts': [
      {
        '__typename': 'v2_ConstellationPost',
        'id': _post,
        'authorId': 'dan',
        'rootExcerpt': 'Tool swap report',
        'status': 0,
        'lastActivityAt': now.toIso8601String(),
        'expiresAt': now.add(const Duration(days: 1)).toIso8601String(),
        'isPinned': false,
        'hiddenReachCount': 0,
        'has_unread': false,
      },
    ],
  });
  return wire;
}

Future<void> _withField(
  WidgetTester tester,
  Future<void> Function(TagLensBodyHarness mounted) check, {
  bool peersCapped = false,
  bool exceedRenderBudget = false,
  Locale locale = const Locale('en'),
  Size size = const Size(1200, 1400),
}) async {
  final sent = <WireSent>[];
  await withRemoteWire(
    {
      'ConstellationFieldFetch': _wireField(
        peersCapped: peersCapped,
        exceedRenderBudget: exceedRenderBudget,
      ),
      'PhantomHiddenEntries': {
        'phantomHiddenEntries': [
          {
            '__typename': 'v2_PhantomHiddenEntry',
            'id': 'hidden-person',
            'displayName': 'Boris V.',
            'ownerDisplayName': 'Olga',
          },
        ],
      },
    },
    sent,
    (remote) async {
      final mounted = await mountTagLensBody(
        tester,
        fieldRepository: ConstellationRepository(remote),
        tagList: _tags,
        memberList: _members,
        waitForField: false,
        locale: locale,
        surfaceSize: size,
      );
      try {
        GetIt.I.registerSingleton<PhantomRepositoryPort>(
          PhantomRepository(remote),
        );
        await settleTagLensBody(tester);
        expect(
          sent.map((request) => request.operationName),
          contains('ConstellationFieldFetch'),
        );
        expect(
          mounted.field.state.field?.peers.map((peer) => peer.id),
          exceedRenderBudget
              ? containsAll(_contacts.keys)
              : unorderedEquals(_contacts.keys),
        );
        await check(mounted);
      } finally {
        // The wire fixture loads an active Post. Dispose its expiry clock
        // before Flutter checks the test's fake zone for pending timers.
        await tester.pumpWidget(const SizedBox.shrink());
        await mounted.field.close();
      }
    },
  );
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await settleTagLensBody(tester);
  await tester.tap(target);
  await settleTagLensBody(tester);
}

Finder _tag(int index) => find.descendant(
  of: find.byType(ConstellationTagRow),
  matching: find.text(_tags[index].name),
);

final _advanced = find.byKey(ConstellationTagRow.modeToggleKey);

Set<String> _listPeople() => {
  for (final element
      in find
          .byWidgetPredicate(
            (widget) => switch (widget.key) {
              ValueKey<String>(:final value) => value.startsWith(
                'constellation.text.person_row.',
              ),
              _ => false,
            },
          )
          .evaluate())
    (element.widget.key! as ValueKey<String>).value.split('.').last,
};

double _mapOpacity(WidgetTester tester, String id) {
  final node = find.byKey(TestIds.key(TestIds.graphNode(id)));
  expect(node, findsOneWidget, reason: '$id still renders on the map');
  final wrappers = find.ancestor(of: node, matching: find.byType(Opacity));
  return tester
      .widgetList<Opacity>(wrappers)
      .fold<double>(1, (opacity, wrapper) => opacity * wrapper.opacity);
}

Future<void> _checkFilterDimensions(
  WidgetTester tester,
  ConstellationCubit field,
) async {
  // Open the same sheet the Field app bar opens.
  unawaited(
    showConstellationFilterSheet(
      tester.element(find.byType(ConstellationTextView)),
      cubit: field,
    ),
  );
  await settleTagLensBody(tester);
  Finder control(String name) => find.byKey(Key('constellation.filter.$name'));

  await _tap(
    tester,
    find.byKey(TestIds.key(TestIds.constellationFilterShowClosed)),
  );
  expect(field.state.membershipFilters.showClosed, isTrue);
  await _tap(
    tester,
    find.byKey(TestIds.key(TestIds.constellationFilterParticipatedOnly)),
  );
  expect(field.state.membershipFilters.participatedOnly, isTrue);
  await _tap(tester, control('capability.tools'));
  expect(field.state.filterCapabilitySlugs, {'tools'});
  await _tap(tester, control('capability.any'));
  expect(field.state.filterCapabilitySlugs, isEmpty);
  await _tap(tester, control('location.hasLocation'));
  expect(field.state.filterLocation, LocationFilter.hasLocation);
  await _tap(tester, control('timing.undated'));
  expect(field.state.filterTiming, isA<TimingFilterUndated>());
  await _tap(tester, control('activity.within_30'));
  expect(
    field.state.filterActivityRecency,
    isA<ActivityRecencyFilterWithinDays>().having(
      (filter) => filter.days,
      'days',
      30,
    ),
  );
  await _tap(tester, control('include_unspecified'));
  expect(field.state.filterIncludeUnspecified, isFalse);

  await _tap(
    tester,
    find.byKey(const Key('constellation.filter.hidden_shared_placeholders')),
  );
  final l10n = L10n.of(tester.element(find.byType(ConstellationTextView)))!;
  final sharedSheet = find.text(l10n.sharedPlaceholderHiddenTitle);
  expect(sharedSheet.hitTestable(), findsOneWidget);
  expect(find.text('Boris V.'), findsOneWidget);
  Navigator.of(tester.element(sharedSheet)).pop();
  await settleTagLensBody(tester);

  await _tap(tester, control('sheet_clear'));
  Navigator.of(tester.element(control('sheet_clear'))).pop();
  await settleTagLensBody(tester);
}

void main() {
  testWidgets('the All tags sheet shows a glyph or icon beside each name', (
    tester,
  ) async {
    await _withField(tester, (m) async {
      await _tap(tester, find.byKey(ConstellationTagRow.allTagsButtonKey));
      final sheet = find.byKey(
        const Key('constellation-all-tags-sheet-scroll'),
      );
      expect(sheet, findsOneWidget);
      Finder inSheet(Finder matching) =>
          find.descendant(of: sheet, matching: matching);
      for (final tag in _tags) {
        final chip = find.ancestor(
          of: inSheet(find.text(tag.name)),
          matching: find.byType(PersonTagChip),
        );
        expect(chip, findsOneWidget);
        expect(
          find.descendant(of: chip, matching: find.text(tag.glyph)),
          findsOneWidget,
        );
      }
      final autoChips = inSheet(find.byType(AutoTagChip));
      expect(autoChips, findsNWidgets(3));
      final iconless = [
        for (final chip in tester.widgetList<AutoTagChip>(autoChips))
          if (find
              .descendant(of: find.byWidget(chip), matching: find.byType(Icon))
              .evaluate()
              .isEmpty)
            chip.name,
      ];
      expect(
        iconless,
        isEmpty,
        reason: 'Unselected automatic tags still have icons',
      );
    });
  });

  testWidgets('List matches the bright map markers through union, intersection '
      'and deselection', (tester) async {
    await _withField(tester, (m) async {
      await frameConstellationFieldAtDistrictDetailForTests(tester, m.field);
      Set<String> brightMapPeople() => {
        for (final id in _contacts.keys)
          if (_mapOpacity(tester, id) == 1) id,
      };
      expect(brightMapPeople(), _contacts.keys.toSet());
      await _tap(tester, _tag(0));
      await _tap(tester, _tag(1));
      final union = brightMapPeople();
      expect(union, {'ann', 'bob', 'cid'});
      m.field.setViewMode(ConstellationViewMode.text);
      await settleTagLensBody(tester);
      expect(_listPeople(), union);

      await _tap(tester, _advanced);
      expect(_listPeople(), {'bob'});
      m.field.setViewMode(ConstellationViewMode.map);
      await settleTagLensBody(tester);
      expect(brightMapPeople(), {'bob'});
      expect(_mapOpacity(tester, tagLensHarnessEgo.id), 1.0);
      for (final id in ['ann', 'cid', 'dan', _request, _post]) {
        expect(
          _mapOpacity(tester, id),
          kConstellationTagLensDimOpacity,
          reason: id,
        );
      }

      // Clear through the user-facing sheet, not by replacing Cubit state.
      await _tap(tester, find.byKey(ConstellationTagRow.allTagsButtonKey));
      await _tap(tester, find.byKey(ConstellationTagRow.clearAllKey));
      Navigator.of(
        tester.element(find.byKey(ConstellationTagRow.clearAllKey)),
      ).pop();
      await settleTagLensBody(tester);
      expect(brightMapPeople(), _contacts.keys.toSet());
      for (final id in [tagLensHarnessEgo.id, _request, _post]) {
        expect(_mapOpacity(tester, id), 1.0, reason: id);
      }
      m.field.setViewMode(ConstellationViewMode.text);
      await settleTagLensBody(tester);
      expect(_listPeople(), _contacts.keys.toSet());

      await _tap(tester, _tag(0));
      await _tap(tester, _tag(1));
      await _tap(tester, _advanced);
      await _tap(tester, _tag(1));
      expect(_advanced, findsNothing);
      await _tap(tester, _tag(1));
      expect(_listPeople(), union, reason: 'reselecting starts in union');
    });
  });

  testWidgets('disjoint tags show a recoverable no-match state only in '
      'intersection', (tester) async {
    await _withField(tester, (m) async {
      m.field.setViewMode(ConstellationViewMode.text);
      await settleTagLensBody(tester);
      await _tap(tester, _tag(2));
      await _tap(tester, _tag(3));
      ConstellationTagLens lens() => ConstellationTagLens(
        filter: m.lens.state,
        people: m.field.state.field!.peers,
        ownTagIdsOf: m.lens.ownTagIdsOf,
        viewerId: m.field.viewerId,
      );
      expect(lens().brightPersonIds, {'ann', 'cid'});
      expect(_listPeople(), lens().brightPersonIds);
      await _tap(tester, _advanced);
      expect(lens().brightPeopleCount, 0);
      expect(_listPeople(), isEmpty);
      expect(
        find.byKey(const Key('constellation.notice.peers_capped')),
        findsNothing,
      );
      final list = find.byType(ConstellationTextView);
      final l10n = L10n.of(tester.element(list))!;
      expect(
        find.byKey(_empty),
        findsOneWidget,
        reason: 'no matches, not a search prompt',
      );
      expect(
        find.descendant(
          of: list,
          matching: find.text(l10n.constellationEmptyFiltered),
        ),
        findsOneWidget,
      );
      final clear = find.descendant(
        of: list,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              (widget.data == l10n.constellationTagsClearAll ||
                  widget.data == l10n.constellationClearFilters),
        ),
      );
      await _tap(tester, clear);
      expect(m.lens.state.isEmpty, isTrue);
      expect(_listPeople(), _contacts.keys.toSet());
      expect(find.byKey(_empty), findsNothing);
    });
  });

  for (final (locale, size, layersOffCopy, notice) in const [
    (Locale('en'), Size(1200, 800), 'All layers are off', 'peers_capped'),
    (
      Locale('ru'),
      Size(375, 667),
      'Все слои выключены',
      'render_budget_capped',
    ),
  ]) {
    testWidgets('the $notice notice and the localized layers-off message '
        'are distinct from no matches', (tester) async {
      if (locale.languageCode == 'ru') await useFieldSheetPhone(tester);
      await _withField(
        tester,
        (m) async {
          m.field.setViewMode(ConstellationViewMode.text);
          await settleTagLensBody(tester);
          final list = find.byType(ConstellationTextView);
          final l10n = L10n.of(tester.element(list))!;
          final noMatchCopy = find.text(l10n.constellationEmptyFiltered);
          await _tap(tester, _tag(0));
          expect(_listPeople(), {'ann', 'bob'});
          expect(
            find.byKey(Key('constellation.notice.$notice')),
            findsOneWidget,
          );
          expect(noMatchCopy, findsNothing);
          await _tap(tester, _tag(0));
          await _checkFilterDimensions(tester, m.field);
          expect(_listPeople(), containsAll(_contacts.keys));

          for (final layer in [
            'requests',
            'posts',
            'degree.first',
            'degree.second',
            'degree.further',
          ]) {
            await _tap(tester, find.byKey(Key('constellation.show.$layer')));
          }
          expect(m.lens.state.isEmpty, isTrue);
          expect(_listPeople(), isEmpty);
          final layersOff = find.descendant(
            of: list,
            matching: find.text(layersOffCopy),
          );
          final visible = layersOff.hitTestable().evaluate().isNotEmpty;
          final announced = find
              .bySemanticsLabel(layersOffCopy)
              .evaluate()
              .isNotEmpty;
          final hadNoMatchCopy = noMatchCopy.evaluate().isNotEmpty;
          // Exercise recovery even if the empty message still uses the wrong copy.
          await _tap(
            tester,
            find.byKey(const Key('constellation.show.degree.first')),
          );
          expect(_listPeople(), containsAll(_contacts.keys));
          expect(layersOff, findsNothing);
          expect(
            hadNoMatchCopy,
            isFalse,
            reason: 'layers off is not a filter miss',
          );
          expect(visible, isTrue, reason: 'say that all layers are off');
          expect(announced, isTrue, reason: 'announce the same localized copy');
        },
        peersCapped: notice == 'peers_capped',
        exceedRenderBudget: notice == 'render_budget_capped',
        locale: locale,
        size: size,
      );
    });
  }
}
