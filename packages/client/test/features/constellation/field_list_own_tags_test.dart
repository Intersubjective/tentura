@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_tag_lens_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_row.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/count_badge_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Иван');
const _account = 'Ucontact00001';
const _anna = 'PHanna0000001';
const _boris = 'PHboris000001';
const _neighbours = (id: 'Tneighbour001', name: 'qa1367');
const _garden = (id: 'Tgarden000001', name: 'Сад');
const _unused = (id: 'Tunused000001', name: 'Архив');
const _ru = Locale('ru');
const _groupToggle = Key('constellation.text.group_by_tags');
const _sheetKey = Key('constellation-all-tags-sheet-scroll');
typedef _Tag = ({String id, String name});

Finder _placeholder(String id) =>
    find.byKey(Key('constellation.text.phantom.$id'));
Finder get _accountRow =>
    find.byKey(const Key('constellation.text.person.$_account'));
Finder _section(String id) =>
    find.byKey(Key('constellation.text.tag_section.$id'));
Finder _inside(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);
Finder _textIn(Finder parent, String text) => _inside(parent, find.text(text));
Finder _countIn(Finder header, String title, String count) =>
    _inside(header, sectionHeaderCountBadge(title, count));
Finder _fieldChip(_Tag tag) =>
    _textIn(find.byType(ConstellationTagRow), tag.name);

Future<void> _tap(WidgetTester tester, Finder control) async {
  expect(control.hitTestable(), findsOneWidget);
  await tester.tap(control);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _group(WidgetTester tester) =>
    _tap(tester, find.byKey(_groupToggle));

bool _isBetween(WidgetTester tester, Finder row, Finder start, Finder next) {
  final top = tester.getTopLeft(row).dy;
  return top >= tester.getBottomLeft(start).dy &&
      tester.getBottomLeft(row).dy <= tester.getTopLeft(next).dy;
}

bool _isBelow(WidgetTester tester, Finder row, Finder header) =>
    tester.getTopLeft(row).dy >= tester.getBottomLeft(header).dy;

void main() {
  testWidgets(
    'a tag carried only in the Field snapshot labels, filters, and groups its placeholder',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final wire = _FieldWire(
        tags: [_neighbours],
        placeholderTags: {
          _anna: [_neighbours.id],
        },
      );
      await _withField(tester, wire, phone: true, () async {
        final anna = _placeholder(_anna);
        final boris = _placeholder(_boris);
        expect(anna, findsOneWidget);
        expect(boris, findsOneWidget);
        expect(_accountRow, findsOneWidget);
        final strings = lookupL10n(_ru);
        expect(
          _textIn(anna, strings.constellationPhantomStatus),
          findsOneWidget,
        );
        final taggedLabel = _textIn(anna, _neighbours.name).evaluate().length;
        expect(_textIn(boris, _neighbours.name), findsNothing);

        await _tap(tester, _fieldChip(_neighbours));
        expect(anna, findsOneWidget);
        expect(_accountRow, findsNothing);
        final untaggedWhileFiltered = boris.evaluate().length;
        await _tap(tester, _fieldChip(_neighbours));
        expect(boris, findsOneWidget);
        expect(_accountRow, findsOneWidget);

        await _group(tester);
        final header = _section(_neighbours.id);
        final next = _section('none');
        expect(header, findsOneWidget);
        expect(next, findsOneWidget);
        expect(anna, findsOneWidget);
        expect(
          {
            'tag name inside the tagged row': taggedLabel,
            'untagged placeholder rows while filtered': untaggedWhileFiltered,
            'rendered tag section count': _countIn(
              header,
              _neighbours.name,
              '1',
            ).evaluate().length,
            'tagged row between its header and the next section': _isBetween(
              tester,
              anna,
              header,
              next,
            ),
          },
          {
            'tag name inside the tagged row': 1,
            'untagged placeholder rows while filtered': 0,
            'rendered tag section count': 1,
            'tagged row between its header and the next section': true,
          },
        );
      });
    },
  );

  testWidgets('the match-all filter keeps only placeholders with both tags', (
    tester,
  ) async {
    await _withField(
      tester,
      _FieldWire(
        tags: [_neighbours, _garden],
        placeholderTags: {
          _anna: [_neighbours.id, _garden.id],
          _boris: [_neighbours.id],
        },
      ),
      () async {
        await _tap(tester, _fieldChip(_neighbours));
        await _tap(tester, _fieldChip(_garden));
        final mode = find.byKey(ConstellationTagRow.modeToggleKey);
        final strings = lookupL10n(_ru);
        expect(_textIn(mode, strings.constellationTagModeOr), findsOneWidget);
        expect(_placeholder(_anna), findsOneWidget);
        expect(_placeholder(_boris), findsOneWidget);

        await _tap(tester, mode);

        expect(_textIn(mode, strings.constellationTagModeAnd), findsOneWidget);
        expect(_placeholder(_anna), findsOneWidget);
        expect(_placeholder(_boris), findsNothing);
      },
    );
  });

  testWidgets(
    'a tag section counts and lists its account and placeholder members',
    (
      tester,
    ) async {
      await _withField(
        tester,
        _FieldWire(
          tags: [_neighbours, _garden],
          memberships: {
            _neighbours.id: {_account},
          },
          placeholderTags: {
            _anna: [_neighbours.id],
            _boris: [_garden.id],
          },
        ),
        () async {
          await _group(tester);
          final header = _section(_neighbours.id);
          final next = _section(_garden.id);
          expect(header, findsOneWidget);
          expect(next, findsOneWidget);
          expect(_accountRow, findsOneWidget);
          expect(_placeholder(_anna), findsOneWidget);
          expect(
            (
              count: _countIn(header, _neighbours.name, '2').evaluate().length,
              accountInSection: _isBetween(tester, _accountRow, header, next),
              placeholderInSection: _isBetween(
                tester,
                _placeholder(_anna),
                header,
                next,
              ),
            ),
            (count: 1, accountInSection: true, placeholderInSection: true),
          );
        },
      );
    },
  );

  testWidgets('the no-tag section counts and contains only untagged people', (
    tester,
  ) async {
    await _withField(
      tester,
      _FieldWire(
        tags: [_neighbours],
        placeholderTags: {
          _anna: [_neighbours.id],
        },
      ),
      () async {
        await _group(tester);
        final header = _section('none');
        final anna = _placeholder(_anna);
        final boris = _placeholder(_boris);
        expect(header, findsOneWidget);
        expect(anna, findsOneWidget);
        expect(boris, findsOneWidget);
        final label = lookupL10n(_ru).constellationListWithoutOwnTags;
        expect(
          (
            count: _countIn(header, label, '2').evaluate().length,
            accountUnderHeader: _isBelow(tester, _accountRow, header),
            untaggedUnderHeader: _isBelow(tester, boris, header),
            taggedAboveHeader:
                tester.getTopLeft(anna).dy < tester.getTopLeft(header).dy,
          ),
          (
            count: 1,
            accountUnderHeader: true,
            untaggedUnderHeader: true,
            taggedAboveHeader: true,
          ),
        );
      },
    );
  });

  testWidgets(
    'a placeholder with two tags counts and appears in both sections',
    (
      tester,
    ) async {
      await _withField(
        tester,
        _FieldWire(
          tags: [_neighbours, _garden],
          placeholderTags: {
            _anna: [_neighbours.id, _garden.id],
          },
        ),
        () async {
          await _group(tester);
          final anna = _placeholder(_anna);
          expect(anna, findsNWidgets(2));
          final first = _section(_neighbours.id);
          final second = _section(_garden.id);
          expect(_countIn(first, _neighbours.name, '1'), findsOneWidget);
          expect(_countIn(second, _garden.name, '1'), findsOneWidget);
          expect(_isBetween(tester, anna.at(0), first, second), isTrue);
          expect(
            _isBetween(tester, anna.at(1), second, _section('none')),
            isTrue,
          );
        },
      );
    },
  );

  testWidgets(
    'unused own tags are hidden in the Field row and All tags sheet',
    (
      tester,
    ) async {
      await _withField(
        tester,
        _FieldWire(
          tags: [_neighbours, _garden, _unused],
          memberships: {
            _neighbours.id: {_account},
          },
          placeholderTags: {
            _anna: [_garden.id],
          },
        ),
        () async {
          expect(_fieldChip(_neighbours), findsOneWidget);
          expect(_fieldChip(_garden), findsOneWidget);
          final unusedInRow = _fieldChip(_unused).evaluate().length;
          await _tap(tester, find.byKey(ConstellationTagRow.allTagsButtonKey));
          final sheet = find.byKey(_sheetKey);
          expect(_textIn(sheet, _neighbours.name), findsOneWidget);
          expect(_textIn(sheet, _garden.name), findsOneWidget);
          expect(
            (
              row: unusedInRow,
              sheet: _textIn(sheet, _unused.name).evaluate().length,
            ),
            (row: 0, sheet: 0),
          );
        },
      );
    },
  );

  testWidgets('the Field offers Add Tag when all own tags are unused', (
    tester,
  ) async {
    await _withField(tester, _FieldWire(tags: [_unused]), () async {
      final row = find.byType(ConstellationTagRow);
      expect(row, findsOneWidget);
      expect(
        _inside(
          row,
          find.widgetWithText(
            TextButton,
            lookupL10n(_ru).constellationTagRowAdd,
          ),
        ).hitTestable(),
        findsOneWidget,
      );
      expect(_fieldChip(_unused), findsNothing);
    });
  });

  testWidgets('grouping omits a tag section with no members', (tester) async {
    await _withField(
      tester,
      _FieldWire(
        tags: [_neighbours, _unused],
        memberships: {
          _neighbours.id: {_account},
        },
      ),
      () async {
        await _group(tester);
        expect(
          _countIn(_section(_neighbours.id), _neighbours.name, '1'),
          findsOneWidget,
        );
        expect(_section(_unused.id), findsNothing);
      },
    );
  });

  testWidgets(
    'removing the last carrier clears the selected tag and restores the List',
    (
      tester,
    ) async {
      final wire = _FieldWire(
        tags: [_neighbours],
        memberships: {
          _neighbours.id: {_anna},
        },
        placeholderTags: {
          _anna: [_neighbours.id],
        },
      );
      await _withField(tester, wire, () async {
        expect(_accountRow, findsOneWidget);
        await _tap(tester, _fieldChip(_neighbours));
        expect(_accountRow, findsNothing);
        await _removeTagFromAnna(tester, wire);
        expect(
          (
            oldChip: _fieldChip(_neighbours).evaluate().length,
            account: _accountRow.evaluate().length,
            taggedPlaceholder: _placeholder(_anna).evaluate().length,
            otherPlaceholder: _placeholder(_boris).evaluate().length,
          ),
          (oldChip: 0, account: 1, taggedPlaceholder: 1, otherPlaceholder: 1),
        );
      });
    },
  );

  testWidgets(
    'a fresh Field load hides an own tag after its last carrier is removed',
    (
      tester,
    ) async {
      final wire = _FieldWire(
        tags: [_neighbours],
        memberships: {
          _neighbours.id: {_anna},
        },
        placeholderTags: {
          _anna: [_neighbours.id],
        },
      );
      await _withField(tester, wire, () async {
        expect(_fieldChip(_neighbours), findsOneWidget);
        await _removeTagFromAnna(tester, wire);
      });
      await _withField(tester, wire, () async {
        expect(_accountRow, findsOneWidget);
        expect(_placeholder(_anna), findsOneWidget);
        expect(_fieldChip(_neighbours), findsNothing);
      });
    },
  );
}

Future<void> _removeTagFromAnna(WidgetTester tester, _FieldWire wire) async {
  await _tap(tester, _placeholder(_anna));
  final panel = find.byType(PhantomContextPanel);
  final tag = _inside(
    panel,
    find.widgetWithText(PersonTagChip, _neighbours.name),
  );
  await _tap(tester, _inside(tag, find.byIcon(Icons.close)));
  final saved = find.text(
    lookupL10n(_ru).peopleTagsRemovedFromPersonOnPeer(_neighbours.name),
  );
  // The panel hides the chip optimistically. Wait for the saved feedback,
  // which follows the membership write and the Field refresh.
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (saved.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump();
  }
  expect(saved, findsOneWidget);
  expect(tag, findsNothing);
  expect(wire.memberships[_neighbours.id], isEmpty);
  expect(wire.placeholderTags[_anna], isEmpty);
  await _tap(
    tester,
    _inside(panel, find.byTooltip(lookupL10n(_ru).buttonClose)),
  );
  expect(panel, findsNothing);
}

Future<void> _withField(
  WidgetTester tester,
  _FieldWire wire,
  Future<void> Function() exercise, {
  bool phone = false,
}) async {
  await tester.runAsync(() async {
    final sent = <WireSent>[];
    await withRemoteWire(const {}, sent, responseFor: wire.respond, (
      remote,
    ) async {
      final sync = buildTestRealtimeSync();
      final tags = PeopleTagsCase(
        PeopleTagsRepository(remote),
        sync.case_,
        env: const Env(),
        logger: Logger('FieldListOwnTagsTest'),
      );
      final lens = ConstellationTagLensCubit(ownTagIdsOf: tags.tagsOfPerson);
      final cubit = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: _viewer.id,
        now: () => wire.now,
      ).createCubit(viewer: _viewer);
      GetIt.I.registerSingleton<PeopleTagsCase>(tags);
      try {
        await tags.load().timeout(const Duration(seconds: 5));
        await cubit.load().timeout(const Duration(seconds: 5));
        expect(cubit.state.loadError, isNull);
        expect(
          sent.map((call) => call.operationName),
          containsAll([
            'ConstellationFieldFetch',
            'PersonTags',
            'PersonTagMemberships',
          ]),
        );
        cubit.setViewMode(ConstellationViewMode.text);
        await pumpConstellationBody(
          tester,
          cubit,
          size: phone ? kPhoneSurface : const Size(1100, 1000),
          disableAnimations: true,
          wrapBody: (body) => BlocProvider.value(value: lens, child: body),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (phone) {
          final context = tester.element(find.byKey(_groupToggle));
          expect(MediaQuery.sizeOf(context), kPhoneSurface);
          expect(Localizations.localeOf(context), _ru);
        }
        await exercise();
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await cubit.close();
        await lens.close();
        await GetIt.I.unregister<PeopleTagsCase>();
        await tags.dispose();
        await sync.port.dispose();
      }
    });
  });
}

/// PersonTagMemberships and the Field snapshot can report different members.
final class _FieldWire {
  _FieldWire({
    required this.tags,
    Map<String, Set<String>> memberships = const {},
    Map<String, List<String>> placeholderTags = const {},
  }) : memberships = {
         for (final tag in tags) tag.id: {...?memberships[tag.id]},
       },
       placeholderTags = {
         for (final entry in placeholderTags.entries)
           entry.key: [...entry.value],
       };

  final now = DateTime.utc(2026, 12, 4);
  final List<_Tag> tags;
  final Map<String, Set<String>> memberships;

  final Map<String, List<String>> placeholderTags;

  Future<Map<String, dynamic>> respond(WireSent request) async {
    switch (request.operationName) {
      case 'ConstellationFieldFetch':
        return constellationFieldWire(
          now: now,
          viewerId: _viewer.id,
          contacts: const {_account: 'Вера'},
          phantoms: [
            constellationPhantomWire(
              _anna,
              'Анна',
              now: now,
              tags: placeholderTags[_anna] ?? const [],
            ),
            constellationPhantomWire(
              _boris,
              'Борис',
              now: now,
              tags: placeholderTags[_boris] ?? const [],
            ),
          ],
        );
      case 'PersonTags':
        return {
          '__typename': 'query_root',
          'personTags': [
            for (final (ord, tag) in tags.indexed)
              {
                '__typename': 'v2_PersonTag',
                'id': tag.id,
                'name': tag.name,
                'glyph': 'T',
                'color': ord,
                'ord': ord,
                'count': memberships[tag.id]!.length,
                'countOffField': 0,
              },
          ],
        };
      case 'PersonTagMemberships':
        return {
          '__typename': 'query_root',
          'personTagMemberships': [
            for (final tag in tags)
              {
                '__typename': 'v2_PersonTagMembers',
                'tagId': tag.id,
                'personIds': memberships[tag.id]!.toList(),
                'inherited': <Object>[],
              },
          ],
        };
      case 'PersonTagMembersApply':
        expect(request.variables['ops'], [
          containsPair('op', 'remove'),
        ]);
        final op = (request.variables['ops'] as List).single as Map;
        expect(op['tagId'], _neighbours.id);
        expect(op['personId'], _anna);
        expect(memberships[_neighbours.id]!.remove(_anna), isTrue);
        expect(placeholderTags[_anna]!.remove(_neighbours.id), isTrue);
        return {'__typename': 'mutation_root', 'personTagMembersApply': true};
    }
    throw StateError('Unexpected operation ${request.operationName}');
  }
}
