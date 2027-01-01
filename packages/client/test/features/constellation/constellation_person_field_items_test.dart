import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_hidden_item.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_person_field_item.dart';
import 'package:tentura/features/constellation/domain/port/constellation_field_hide_port.dart';
import 'package:tentura/features/constellation/domain/port/constellation_person_field_items_port.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_person_field_items_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_person_field_items_section.dart';
import 'package:tentura/features/profile_view/domain/port/person_shared_context_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/search_field_expectations.dart';
import 'fixtures/constellation_case_builders.dart';
import '../../support/typography_expectations.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _ego = Profile(id: 'ego', displayName: 'Ego');
final _loadedAt = DateTime.utc(2026, 11, 5, 12);

final class _StubRepository implements ConstellationRepositoryPort {
  _StubRepository(this.field);
  final ConstellationField field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => field;
}

final class _FakeItemsPort implements ConstellationPersonFieldItemsPort {
  _FakeItemsPort(this.handler);

  final Future<ConstellationPersonFieldItemsPage> Function({
    required String personId,
    required ConstellationPersonFieldBucket bucket,
    String query,
    String? cursor,
  })
  handler;

  final calls =
      <
        ({
          String personId,
          ConstellationPersonFieldBucket bucket,
          String query,
          String? cursor,
        })
      >[];

  @override
  Future<ConstellationPersonFieldItemsPage> fetch({
    required String personId,
    required ConstellationPersonFieldBucket bucket,
    String query = '',
    String? cursor,
  }) async {
    calls.add((
      personId: personId,
      bucket: bucket,
      query: query,
      cursor: cursor,
    ));
    return handler(
      personId: personId,
      bucket: bucket,
      query: query,
      cursor: cursor,
    );
  }
}

final class _RecordingHidePort implements ConstellationFieldHidePort {
  final hideCalls = <({int targetKind, String targetId})>[];
  final unhideCalls = <({int targetKind, String targetId})>[];

  @override
  Future<void> hide({
    String? duration,
    required int targetKind,
    required String targetId,
  }) async {
    hideCalls.add((targetKind: targetKind, targetId: targetId));
  }

  @override
  Future<void> unhide({
    required int targetKind,
    required String targetId,
  }) async {
    unhideCalls.add((targetKind: targetKind, targetId: targetId));
  }

  @override
  Future<List<ConstellationFieldHiddenItem>> fetchHiddenItems({
    String? cursor,
  }) async => const [];
}

ConstellationField _field() => ConstellationField(
  loadedAt: _loadedAt,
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
      id: 'req-active',
      authorId: 'am',
      title: 'Active boxes',
      status: 0,
      lastActivityAt: _loadedAt,
    ),
  ],
);

Future<ConstellationCubit> _cubit({
  required _FakeItemsPort itemsPort,
  _RecordingHidePort? hidePort,
  ConstellationField? field,
}) async {
  final hide = hidePort ?? _RecordingHidePort();
  final fixture = ConstellationStoreFixture(
    _StubRepository(field ?? _field()),
    accountId: 'ego',
  );
  final cubit = ConstellationCubit(
    case_: fixture.store,
    viewer: _ego,
    fieldHideCase: buildTestFieldHideCase(
      hide,
      fixture.store,
    ),
    personFieldItemsCase: ConstellationPersonFieldItemsCase(
      itemsPort,
    ),
  );
  await cubit.stream.firstWhere((s) => s.status is StateIsSuccess);
  return cubit;
}

Widget _app(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
  locale: locale,
  theme: TenturaTheme.light(),
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: TenturaResponsiveScope(child: child),
);

final class _SharedWork implements PersonSharedContextPort {
  _SharedWork(this.rows);

  List<PersonSharedContext> rows;
  final calls = <String>[];

  @override
  Future<List<PersonSharedContext>> fetchSharedContexts(String userId) async {
    calls.add(userId);
    return rows;
  }
}

const _joint = (beaconId: 'joint', title: 'Garden team');
const _other = (beaconId: 'other', title: 'Library move');

ConstellationPersonFieldItem _item(
  String id, {
  String? title,
  bool post = false,
  bool hidden = false,
  int status = 0,
}) => ConstellationPersonFieldItem(
  id: id,
  kind: post
      ? ConstellationFieldTargetKind.post
      : ConstellationFieldTargetKind.request,
  authorId: 'am',
  title: title ?? id,
  rootExcerpt: title ?? id,
  status: status,
  hidden: hidden,
  lastActivityAt: _loadedAt,
);

_FakeItemsPort _authored(List<ConstellationPersonFieldItem> items) =>
    _FakeItemsPort(
      ({required personId, required bucket, query = '', cursor}) async =>
          ConstellationPersonFieldItemsPage(
            items: items,
            counts: ConstellationPersonFieldCounts(
              active: items.length,
              closed: 0,
              hidden: 0,
            ),
          ),
    );

Finder _row(String id) => find.byKey(Key('constellation.person_items.row.$id'));
Finder _tab(String bucket) =>
    find.byKey(Key('constellation.person_items.tab.$bucket'));
Finder get _tabs => find.byKey(const Key('constellation.person_items.tabs'));

Future<void> _press(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _showWork(
  WidgetTester tester,
  ConstellationCubit cubit, {
  ValueNotifier<String>? person,
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpPeopleTagsWidget(
    _app(
      BlocProvider.value(
        value: cubit,
        child: Scaffold(
          body: SingleChildScrollView(
            child: person == null
                ? const ConstellationPersonFieldItemsSection(personId: 'am')
                : ValueListenableBuilder<String>(
                    valueListenable: person,
                    builder: (_, id, _) =>
                        ConstellationPersonFieldItemsSection(personId: id),
                  ),
          ),
        ),
      ),
      locale: locale,
    ),
  );
  await tester.pumpAndSettle();
}

Future<ConstellationCubit> _workCubit(
  _SharedWork shared, {
  _FakeItemsPort? authored,
  _RecordingHidePort? hide,
  ConstellationField? field,
}) async {
  GetIt.I.registerSingleton<PersonSharedContextPort>(shared);
  addTearDown(() => GetIt.I.unregister<PersonSharedContextPort>());
  final cubit = await _cubit(
    itemsPort: authored ?? _authored([]),
    hidePort: hide,
    field: field,
  );
  addTearDown(cubit.close);
  return cubit;
}

ConstellationField _nearbyField() => _field().copyWith(
  requests: const [
    ConstellationRequest(
      id: 'assisted',
      authorId: 'am',
      title: 'Only an offer',
      status: 0,
      viewerHasActiveHelpOffer: true,
      viewerHasForwardEdge: true,
      forwardedBy: (id: 'am', displayName: 'Alex'),
    ),
    ConstellationRequest(
      id: 'revoked',
      authorId: 'am',
      title: 'No longer readable',
      status: 0,
      pinState: 'noAccess',
    ),
  ],
);

void main() {
  group('Field person items search control', () {
    final field = find.byKey(
      TestIds.key(TestIds.constellationPersonItemsSearch),
    );
    for (final (language, hint) in const [
      ('en', 'Search their items'),
      ('ru', 'Поиск по их материалам'),
    ]) {
      testWidgets('$language uses shared search with the localized label', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        try {
          final cubit = await _workCubit(_SharedWork([]));
          await _showWork(tester, cubit, locale: Locale(language));

          expectSharedSearch(field);
          expect(find.byType(SearchBar), findsNothing);
          expectSearchLabel(tester, field, hint);
        } finally {
          semantics.dispose();
        }
      });
    }

    testWidgets(
      'composition keeps the input focused and the Clear control mounted',
      (
        tester,
      ) async {
        final cubit = await _workCubit(_SharedWork([]));
        await _showWork(tester, cubit);
        final clear = SearchClearJourney(tester, field);
        final glyph = find.descendant(
          of: field,
          matching: find.byIcon(Icons.clear),
        );
        final button = find.ancestor(
          of: glyph,
          matching: find.byType(IconButton),
        );
        final initial = button.evaluate().toList();
        expect(glyph.hitTestable(), findsNothing);
        expect(
          initial.map((e) => (e.widget as IconButton).onPressed),
          everyElement(isNull),
        );

        await tester.showKeyboard(field);
        await tester.pump();
        EditableText editable() =>
            tester.widget<EditableText>(searchEditable(field));
        final controller = editable().controller;
        expect(controller.text, isEmpty);
        final focus = editable().focusNode;
        expect(focus.hasFocus, isTrue);
        final buttonsDuringTyping = <Element>[];
        for (final (text, composing) in const [
          ('へ', TextRange(start: 0, end: 1)),
          ('へる', TextRange(start: 0, end: 2)),
          ('ヘルパー', TextRange.empty),
        ]) {
          tester.testTextInput.updateEditingValue(
            TextEditingValue(
              text: text,
              composing: composing,
              selection: TextSelection.collapsed(offset: text.length),
            ),
          );
          await tester.pumpAndSettle();
          expect(editable().controller, same(controller));
          expect(editable().focusNode, same(focus));
          expect(focus.hasFocus, isTrue);
          expect(glyph.hitTestable(), findsOneWidget);
          expect(tester.widget<IconButton>(button).onPressed, isNotNull);
          buttonsDuringTyping.add(tester.element(button));
        }

        await clear.tap();
        expect(glyph.hitTestable(), findsNothing);
        clear.expectReset();
        expect(buttonsDuringTyping, everyElement(same(initial.single)));
      },
    );
  });
  group('Shared work in the Field person panel', () {
    setUpAll(loadBundledBodyFont);
    testWidgets(
      'mixed work keeps shared Requests first without changing authored bucket counts',
      (tester) async {
        final shared = _SharedWork([_other, _joint]);
        final authored = _FakeItemsPort(
          ({required personId, required bucket, query = '', cursor}) async =>
              ConstellationPersonFieldItemsPage(
                items: switch (bucket) {
                  ConstellationPersonFieldBucket.active => [
                    _item('joint', title: _joint.title),
                    _item('chairs'),
                    _item('boxes'),
                  ],
                  ConstellationPersonFieldBucket.closed => [],
                  ConstellationPersonFieldBucket.hidden => [
                    _item('hidden', hidden: true),
                  ],
                },
                counts: const ConstellationPersonFieldCounts(
                  active: 3,
                  closed: 0,
                  hidden: 1,
                ),
              ),
        );
        final cubit = await _workCubit(
          shared,
          authored: authored,
          field: _nearbyField(),
        );
        await _showWork(tester, cubit);
        void verifyBucket(Set<String> visible) {
          final top = tester.getTopLeft(_tabs).dy;
          expect(tester.widget<TenturaUnderlineTabs>(_tabs).badges, [3, 0, 1]);
          for (final (bucket, count) in [('active', '3'), ('hidden', '1')]) {
            expect(
              find.descendant(of: _tab(bucket), matching: find.text(count)),
              findsOneWidget,
            );
          }
          for (final row in [_joint, _other]) {
            expect(_row(row.beaconId), findsOneWidget);
            expect(find.text(row.title), findsOneWidget);
            expect(
              tester.getBottomLeft(_row(row.beaconId)).dy,
              lessThanOrEqualTo(top),
            );
          }
          for (final id in [
            'chairs',
            'boxes',
            'hidden',
            'assisted',
            'revoked',
          ]) {
            expect(
              _row(id),
              visible.contains(id) ? findsOneWidget : findsNothing,
            );
            if (visible.contains(id)) {
              expect(tester.getTopLeft(_row(id)).dy, greaterThan(top));
            }
          }
          expect(find.text('No longer readable'), findsNothing);
          expect(find.text('Only an offer'), findsNothing);
        }

        verifyBucket({'chairs', 'boxes'});
        final top = tester.getTopLeft(_tabs).dy;
        for (final match in [
          find.byType(TenturaCountBadge),
          find.byType(Badge),
          find.textContaining(RegExp(r'\d')),
        ]) {
          for (final element in match.evaluate()) {
            expect(
              tester
                  .getTopLeft(
                    find.byElementPredicate((e) => identical(e, element)),
                  )
                  .dy,
              greaterThanOrEqualTo(top),
              reason: 'Shared work is a capped list, not a total',
            );
          }
        }
        await _press(tester, _tab('hidden'));
        verifyBucket({'hidden'});
        await _press(tester, _tab('closed'));
        verifyBucket({});
      },
    );

    testWidgets(
      'paging suppresses a repeated shared Request but not a Post with the same id',
      (tester) async {
        final authored = _FakeItemsPort(
          ({required personId, required bucket, query = '', cursor}) async =>
              ConstellationPersonFieldItemsPage(
                items: cursor == null
                    ? [_item('first')]
                    : [
                        _item('joint', title: _joint.title),
                        _item('joint', title: 'Separate Post', post: true),
                      ],
                nextCursor: cursor == null ? 'more' : null,
                counts: const ConstellationPersonFieldCounts(
                  active: 3,
                  closed: 0,
                  hidden: 0,
                ),
              ),
        );
        final cubit = await _workCubit(
          _SharedWork([_joint]),
          authored: authored,
        );
        await _showWork(tester, cubit);
        expect(find.text(_joint.title), findsOneWidget);
        await _press(
          tester,
          find.byKey(TestIds.key(TestIds.constellationPersonItemsLoadMore)),
        );
        expect(authored.calls.last.cursor, 'more');
        expect(find.text(_joint.title), findsOneWidget);
        expect(find.text('first'), findsOneWidget);
        expect(find.text('Separate Post'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text(_joint.title)).dy,
          lessThan(tester.getTopLeft(_tabs).dy),
        );
        expect(
          tester.getTopLeft(find.text('Separate Post')).dy,
          greaterThan(tester.getTopLeft(_tabs).dy),
        );
        expect(tester.widget<TenturaUnderlineTabs>(_tabs).badges, [3, 0, 0]);
      },
    );

    for (final count in [19, 20]) {
      testWidgets(
        '$count shared rows show a profile continuation only at the server cap',
        (tester) async {
          final navigator = registerFakeAppNavigator();
          final shared = _SharedWork([
            for (var i = 0; i < count; i++) (beaconId: 'b$i', title: 'Team $i'),
          ]);
          final cubit = await _workCubit(shared);
          await _showWork(tester, cubit);
          for (final row in shared.rows) {
            expect(_row(row.beaconId), findsOneWidget);
            expect(find.text(row.title), findsOneWidget);
          }
          final more = find.textContaining(
            RegExp(
              r'(?=.*\b(may|might|could)\b)(?=.*more)(?=.*shared)(?=.*requests)',
              caseSensitive: false,
            ),
          );
          expect(more, count == 20 ? findsOneWidget : findsNothing);
          if (count == 20) {
            expect(
              tester.getTopLeft(more).dy,
              lessThan(tester.getTopLeft(_tabs).dy),
            );
            final link = find.textContaining(
              RegExp('profile', caseSensitive: false),
            );
            await _press(tester, link.evaluate().isEmpty ? more : link);
            expect(
              navigator.named('openProfile').map((call) => call.args['id']),
              ['am'],
            );
          }
        },
      );
    }

    for (final language in ['en', 'ru']) {
      testWidgets(
        '$language explains shared membership without inferring assistance or forwarding from the map',
        (tester) async {
          await usePhoneSurface(tester);
          final cubit = await _workCubit(
            _SharedWork([_joint]),
            field: _nearbyField(),
          );
          await _showWork(tester, cubit, locale: Locale(language));
          expect(
            cubit.requestById('assisted')?.viewerHasActiveHelpOffer,
            isTrue,
          );
          expect(_row('assisted'), findsNothing);
          expect(find.text('Only an offer'), findsNothing);
          final ru = language == 'ru';
          final caption = find.textContaining(
            RegExp(
              ru ? 'предложени[а-яё]* помощи' : 'help offers|offers of help',
              caseSensitive: false,
            ),
          );
          expect(caption, findsOneWidget);
          expect(_row('joint'), findsOneWidget);
          final copy = tester.widget<Text>(caption).data!;
          final arb =
              jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
                  as Map<String, dynamic>;
          expect(
            arb.entries
                .where((e) => !e.key.startsWith('@'))
                .map((e) => e.value),
            contains(copy),
            reason: 'Ship the rendered caption in app_$language.arb',
          );
          final line = copy.toLowerCase();
          expect(
            line,
            isNot(
              matches(
                RegExp(
                  ru
                      ? '(^|[^а-яё])(все|всё|всех|кажд[а-яё]*|полн[а-яё]* список)(?![а-яё])'
                      : r'\b(all|every|everything|complete|entire)\b',
                ),
              ),
            ),
            reason: 'The capped shared list cannot promise completeness',
          );
          expect(
            line,
            isNot(
              matches(
                RegExp(
                  ru ? 'маяк|комнат|инбокс' : r'\b(beacons?|rooms?|inbox)\b',
                ),
              ),
            ),
          );
          expect(
            tester.renderObject<RenderParagraph>(caption).didExceedMaxLines,
            isFalse,
          );
          expect(line, isNot(contains('\n')));
          for (final concept
              in ru
                  ? [
                      'запрос',
                      'оба|вместе|обоих|обе',
                      'участв',
                      'пересыл',
                      '(общ|совместн)[а-яё]* (пост|публикац)',
                      'не (показ|отображ|включ|перечисл)|нет|без ',
                    ]
                  : [
                      'requests',
                      'both|together',
                      'take part|participat|involved',
                      'forward',
                      'shared posts',
                      "not |n’t |n't |excluded|omitted",
                    ]) {
            expect(line, matches(RegExp(concept)));
          }
          expect(
            tester.getBottomLeft(caption).dy,
            lessThanOrEqualTo(tester.getTopLeft(_tabs).dy),
          );
          final claim = RegExp(
            r'\b(assisted|helped|offered help|forwarded)\b|помог(ла|ал|ли)?\s|предложил[аи]? помощь|переслал[аи]?',
            caseSensitive: false,
          );
          expect(find.textContaining(claim), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'only matching snapshot thumbnails replace the Request and Post icons',
      (tester) async {
        // Distinct one-pixel PNGs make swapped covers observable even if the
        // image provider copies the bytes.
        ImageEntity thumb(String id, String png) => ImageEntity(
          id: id,
          authorId: 'am',
          imageBytes: base64Decode(png),
        );
        final covers = {
          'joint': thumb(
            'joint',
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
          ),
          'req-active': thumb(
            'req-active',
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNg+M8AAAICAQB7CYF4AAAAAElFTkSuQmCC',
          ),
          'post': thumb(
            'post',
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC',
          ),
        };
        final field = _field().copyWith(
          requests: [
            for (final id in ['joint', 'req-active'])
              ConstellationRequest(
                id: id,
                authorId: 'am',
                title: id,
                status: 0,
                coverThumb: covers[id],
              ),
          ],
          posts: [
            ConstellationPost(
              id: 'post',
              authorId: 'am',
              rootExcerpt: 'post',
              lastActivityAt: _loadedAt,
              coverThumb: covers['post'],
            ),
          ],
        );
        final cubit = await _workCubit(
          _SharedWork([_joint, _other]),
          field: field,
          authored: _authored([
            _item('req-active'),
            _item('post', post: true),
            _item('missing-post', post: true),
          ]),
        );
        await _showWork(tester, cubit);
        void beside(String id, Finder visual) {
          expect(_row(id), findsOneWidget);
          expect(visual, findsOneWidget);
          final rect = tester.getRect(visual);
          final title = tester.getRect(_row(id));
          expect(rect.right, lessThanOrEqualTo(title.left));
          expect(rect.top, lessThan(title.bottom));
          expect(rect.bottom, greaterThan(title.top));
        }

        for (final entry in covers.entries) {
          beside(
            entry.key,
            find.byWidgetPredicate((widget) {
              if (widget is! Image) return false;
              final provider = widget.image;
              final source = provider is ResizeImage
                  ? provider.imageProvider
                  : provider;
              return source is MemoryImage &&
                  base64Encode(source.bytes) ==
                      base64Encode(entry.value.imageBytes!);
            }),
          );
        }
        expect(find.byType(Image), findsNWidgets(3));
        beside('other', find.byIcon(Icons.assignment_outlined));
        beside('missing-post', find.byIcon(Icons.article_outlined));
      },
    );

    testWidgets(
      'opening, switching people, tabs, committed searches, hiding, restoring and reload refresh both lists',
      (tester) async {
        final shared = _SharedWork([_joint]);
        final hide = _RecordingHidePort();
        final authored = _FakeItemsPort(({
          required personId,
          required bucket,
          query = '',
          cursor,
        }) async {
          final hidden = hide.hideCalls.length > hide.unhideCalls.length;
          return ConstellationPersonFieldItemsPage(
            items: [
              if (bucket ==
                  (hidden
                      ? ConstellationPersonFieldBucket.hidden
                      : ConstellationPersonFieldBucket.active))
                _item('req-active', hidden: hidden),
            ],
            counts: ConstellationPersonFieldCounts(
              active: hidden ? 0 : 1,
              closed: 0,
              hidden: hidden ? 1 : 0,
            ),
          );
        });
        final cubit = await _workCubit(
          shared,
          authored: authored,
          hide: hide,
          field: _field().copyWith(
            peers: [
              ..._field().peers,
              const ConstellationPerson(id: 'sam', displayName: 'Sam'),
            ],
          ),
        );
        void refreshed(
          String action, {
          String person = 'am',
          String bucket = 'active',
          String query = '',
        }) {
          expect(authored.calls, isNotEmpty, reason: action);
          expect(authored.calls.last.personId, person, reason: action);
          expect(authored.calls.last.bucket.wireValue, bucket, reason: action);
          expect(authored.calls.last.query, query, reason: action);
          expect(shared.calls, isNotEmpty, reason: action);
          expect(shared.calls, everyElement(person), reason: action);
          authored.calls.clear();
          shared.calls.clear();
        }

        await _showWork(tester, cubit);
        refreshed('open');
        await tester.pumpWidget(const SizedBox.shrink());
        final person = ValueNotifier('am');
        addTearDown(person.dispose);
        await _showWork(tester, cubit, person: person);
        refreshed('reopen');
        final section = find.byType(ConstellationPersonFieldItemsSection);
        final mountedPanel = tester.element(section);
        Future<void> switchTo(String id) async {
          person.value = id;
          await tester.pumpAndSettle();
          expect(tester.element(section), same(mountedPanel));
          refreshed('change person to $id', person: id);
        }

        shared.rows = [_other];
        await switchTo('sam');
        expect(_row('joint'), findsNothing);
        expect(_row('other'), findsOneWidget);
        shared.rows = [_joint];
        await switchTo('am');
        expect(_row('joint'), findsOneWidget);
        expect(_row('other'), findsNothing);
        await _press(tester, find.text('Hide Request'));
        await _press(tester, find.text('For 1 day'));
        expect(hide.hideCalls.single.targetId, 'req-active');
        refreshed('hide');
        await _press(tester, _tab('hidden'));
        refreshed('hidden tab', bucket: 'hidden');
        await _press(tester, find.text('Show again'));
        expect(hide.unhideCalls.single.targetId, 'req-active');
        refreshed('show again', bucket: 'hidden');
        await _press(tester, _tab('active'));
        refreshed('active tab');
        final search = find.byKey(
          TestIds.key(TestIds.constellationPersonItemsSearch),
        );
        await tester.ensureVisible(search);
        await tester.enterText(search, 'active');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        refreshed('committed search', query: 'active');
        await cubit.load();
        await tester.pumpAndSettle();
        refreshed('Field reload', query: 'active');
      },
    );

    for (final trigger in [
      'Field reload',
      'person change',
      'tab change',
      'committed search',
      'Hide Request',
      'Show again',
      'reopen',
    ]) {
      testWidgets(
        '$trigger removes a revoked shared Request and its stale Active count',
        (tester) async {
          final shared = _SharedWork([_joint]);
          final hide = _RecordingHidePort();
          var readable = true;
          // Manage a different, closed Request so that Hide/Show themselves
          // cannot explain the disappearance of the one active Request.
          final manage = trigger == 'Hide Request' || trigger == 'Show again';
          final initiallyHidden = trigger == 'Show again';
          final authored = _FakeItemsPort(({
            required personId,
            required bucket,
            query = '',
            cursor,
          }) async {
            final hidden = initiallyHidden
                ? hide.unhideCalls.isEmpty
                : hide.hideCalls.isNotEmpty;
            return ConstellationPersonFieldItemsPage(
              items: [
                if (readable && bucket == ConstellationPersonFieldBucket.active)
                  _item('joint', title: _joint.title),
                if (manage &&
                    bucket ==
                        (hidden
                            ? ConstellationPersonFieldBucket.hidden
                            : ConstellationPersonFieldBucket.closed))
                  _item('managed', status: 6, hidden: hidden),
              ],
              counts: ConstellationPersonFieldCounts(
                active: readable ? 1 : 0,
                closed: manage && !hidden ? 1 : 0,
                hidden: manage && hidden ? 1 : 0,
              ),
            );
          });
          final cubit = await _workCubit(
            shared,
            authored: authored,
            hide: hide,
            field: _field().copyWith(
              peers: [
                ..._field().peers,
                const ConstellationPerson(id: 'sam', displayName: 'Sam'),
              ],
              requests: [
                if (manage && !initiallyHidden)
                  const ConstellationRequest(
                    id: 'managed',
                    authorId: 'am',
                    title: 'managed',
                    status: 6,
                  ),
              ],
            ),
          );
          final person = ValueNotifier('am');
          addTearDown(person.dispose);
          await _showWork(tester, cubit, person: person);
          if (manage) {
            await _press(tester, _tab(initiallyHidden ? 'hidden' : 'closed'));
          }
          expect(_row('joint'), findsOneWidget);
          final wasShared =
              tester.getBottomLeft(_row('joint')).dy <=
              tester.getTopLeft(_tabs).dy;
          expect(
            find.descendant(of: _tab('active'), matching: find.text('1')),
            findsOneWidget,
          );
          shared.calls.clear();
          authored.calls.clear();
          shared.rows = [];
          readable = false;
          switch (trigger) {
            case 'Field reload':
              await cubit.load();
              await tester.pumpAndSettle();
            case 'person change':
              person.value = 'sam';
              await tester.pumpAndSettle();
              expect(shared.calls, contains('sam'));
              expect(authored.calls.last.personId, 'sam');
              expect(_row('joint'), findsNothing);
              expect(
                tester.widget<TenturaUnderlineTabs>(_tabs).badges!.first,
                0,
              );
              person.value = 'am';
              await tester.pumpAndSettle();
            case 'reopen':
              await tester.pumpWidget(const SizedBox.shrink());
              await _showWork(tester, cubit);
            case 'tab change':
              await _press(tester, _tab('closed'));
            case 'committed search':
              final search = find.byKey(
                TestIds.key(TestIds.constellationPersonItemsSearch),
              );
              await tester.ensureVisible(search);
              await tester.enterText(search, 'Garden');
              await tester.pump(const Duration(milliseconds: 350));
              await tester.pumpAndSettle();
              expect(authored.calls.last.query, 'Garden');
            case 'Hide Request':
              await _press(tester, find.text(trigger));
              await _press(tester, find.text('Forever'));
              expect(hide.hideCalls.single.targetId, 'managed');
            case 'Show again':
              await _press(tester, find.text(trigger));
              expect(hide.unhideCalls.single.targetId, 'managed');
          }
          expect(_row('joint'), findsNothing);
          expect(find.text(_joint.title), findsNothing);
          expect(tester.widget<TenturaUnderlineTabs>(_tabs).badges!.first, 0);
          expect(
            find.descendant(of: _tab('active'), matching: find.text('1')),
            findsNothing,
          );
          expect(
            wasShared,
            isTrue,
            reason:
                'Before revocation the Request belongs above the authored tabs',
          );
          expect(shared.calls, contains('am'));
          expect(authored.calls.map((call) => call.personId), contains('am'));
        },
      );
    }
  });

  group('Opening items from a Field person panel', () {
    setUpAll(loadBundledBodyFont);
    for (final post in [false, true]) {
      testWidgets(
        'a ${post ? 'Post' : 'Request'} missing from the Field opens detail',
        (
          tester,
        ) async {
          final navigator = registerFakeAppNavigator();
          const id = 'panel-only';
          final port = _FakeItemsPort(
            ({
              required personId,
              required bucket,
              query = '',
              cursor,
            }) async => ConstellationPersonFieldItemsPage(
              items: [
                ConstellationPersonFieldItem(
                  id: id,
                  kind: post
                      ? ConstellationFieldTargetKind.post
                      : ConstellationFieldTargetKind.request,
                  authorId: 'am',
                  title: 'Weekend workshop',
                  rootExcerpt: 'Weekend workshop',
                  status: 0,
                  hidden: false,
                  lastActivityAt: _loadedAt,
                ),
              ],
              counts: const ConstellationPersonFieldCounts(
                active: 1,
                closed: 0,
                hidden: 0,
              ),
            ),
          );
          final cubit = await _cubit(itemsPort: port);
          addTearDown(cubit.close);
          expect(cubit.requestById(id), isNull);
          expect(cubit.postById(id), isNull);
          await pumpConstellationBody(
            tester,
            cubit,
            size: const Size(1024, 800),
            locale: const Locale('en'),
            disableAnimations: true,
          );
          final person = find.byKey(TestIds.key(TestIds.graphNode('am')));
          await tester.tap(person.hitTestable());
          await tester.pumpAndSettle();
          final row = find.byKey(
            const Key('constellation.person_items.row.$id'),
          );
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          expect(row.hitTestable(), findsOneWidget);
          await tester.tap(row.hitTestable());
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('constellation.request_preview')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('constellation.post_preview')),
            findsNothing,
          );
          expect(navigator.named('openBeacon').map((call) => call.args['id']), [
            id,
          ]);
        },
      );
    }
  });

  group('Person Field items panel (#255 l9k5.10)', () {
    testWidgets('tabs load bucket-specific items with counts', (tester) async {
      final port = _FakeItemsPort(
        ({
          required personId,
          required bucket,
          query = '',
          cursor,
        }) async {
          return ConstellationPersonFieldItemsPage(
            items: [
              ConstellationPersonFieldItem(
                id: 'item-${bucket.wireValue}',
                kind: ConstellationFieldTargetKind.request,
                authorId: 'am',
                title: 'Title ${bucket.wireValue}',
                rootExcerpt: '',
                status: 0,
                hidden: bucket == ConstellationPersonFieldBucket.hidden,
                lastActivityAt: _loadedAt,
              ),
            ],
            counts: const ConstellationPersonFieldCounts(
              active: 1,
              closed: 2,
              hidden: 3,
            ),
          );
        },
      );
      final cubit = await _cubit(itemsPort: port);
      addTearDown(cubit.close);

      await tester.pumpPeopleTagsWidget(
        _app(
          BlocProvider.value(
            value: cubit,
            child: const Scaffold(
              body: ConstellationPersonFieldItemsSection(personId: 'am'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Title active'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('constellation.person_items.tab.closed')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Title closed'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('constellation.person_items.tab.hidden')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Title hidden'), findsOneWidget);
    });

    testWidgets('search passes query to the server', (tester) async {
      final port = _FakeItemsPort(
        ({
          required personId,
          required bucket,
          query = '',
          cursor,
        }) async => emptyConstellationPersonFieldItemsPage,
      );
      final cubit = await _cubit(itemsPort: port);
      addTearDown(cubit.close);

      await tester.pumpPeopleTagsWidget(
        _app(
          BlocProvider.value(
            value: cubit,
            child: const Scaffold(
              body: ConstellationPersonFieldItemsSection(personId: 'am'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final search = find.byKey(
        TestIds.key(TestIds.constellationPersonItemsSearch),
      );
      const composing = TextEditingValue(
        text: 'ladder',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 0, end: 6),
      );
      await tester.showKeyboard(search);
      tester.testTextInput.updateEditingValue(composing);
      await tester.pump(const Duration(milliseconds: 350));
      expect(port.calls.map((c) => c.query), ['']);
      tester.testTextInput.updateEditingValue(
        composing.copyWith(composing: TextRange.empty),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      expect(port.calls.last.query, 'ladder');
      expect(port.calls.last.bucket, ConstellationPersonFieldBucket.active);
      expect(port.calls.last.personId, 'am');
      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();
      expect(port.calls.map((c) => c.query), ['', 'ladder', '']);
    });

    testWidgets('Hide calls fieldHide and refreshes', (tester) async {
      final hidePort = _RecordingHidePort();
      var loads = 0;
      final port = _FakeItemsPort(
        ({
          required personId,
          required bucket,
          query = '',
          cursor,
        }) async {
          loads++;
          if (bucket == ConstellationPersonFieldBucket.active && loads == 1) {
            return ConstellationPersonFieldItemsPage(
              items: [
                ConstellationPersonFieldItem(
                  id: 'req-active',
                  kind: ConstellationFieldTargetKind.request,
                  authorId: 'am',
                  title: 'Hide me',
                  rootExcerpt: '',
                  status: 0,
                  hidden: false,
                  lastActivityAt: _loadedAt,
                ),
              ],
            );
          }
          return emptyConstellationPersonFieldItemsPage;
        },
      );
      final cubit = await _cubit(itemsPort: port, hidePort: hidePort);
      addTearDown(cubit.close);

      await tester.pumpPeopleTagsWidget(
        _app(
          BlocProvider.value(
            value: cubit,
            child: const Scaffold(
              body: ConstellationPersonFieldItemsSection(personId: 'am'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Hide Request'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('For a week'));
      await tester.pumpAndSettle();

      expect(hidePort.hideCalls, hasLength(1));
      expect(hidePort.hideCalls.single.targetId, 'req-active');
    });

    testWidgets('Show again on Hidden tab calls fieldUnhide', (tester) async {
      final hidePort = _RecordingHidePort();
      final port = _FakeItemsPort(
        ({
          required personId,
          required bucket,
          query = '',
          cursor,
        }) async {
          if (bucket == ConstellationPersonFieldBucket.hidden) {
            return ConstellationPersonFieldItemsPage(
              items: [
                ConstellationPersonFieldItem(
                  id: 'req-hidden',
                  kind: ConstellationFieldTargetKind.request,
                  authorId: 'am',
                  title: 'Hidden one',
                  rootExcerpt: '',
                  status: 0,
                  hidden: true,
                  lastActivityAt: _loadedAt,
                ),
              ],
            );
          }
          return emptyConstellationPersonFieldItemsPage;
        },
      );
      final cubit = await _cubit(itemsPort: port, hidePort: hidePort);
      addTearDown(cubit.close);

      await tester.pumpPeopleTagsWidget(
        _app(
          BlocProvider.value(
            value: cubit,
            child: const Scaffold(
              body: ConstellationPersonFieldItemsSection(personId: 'am'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('constellation.person_items.tab.hidden')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Show again'));
      await tester.pumpAndSettle();

      expect(hidePort.unhideCalls, hasLength(1));
      expect(hidePort.unhideCalls.single.targetId, 'req-hidden');
    });

    testWidgets('Load more requests the next cursor page', (tester) async {
      final port = _FakeItemsPort(
        ({
          required personId,
          required bucket,
          query = '',
          cursor,
        }) async {
          if (cursor == null) {
            return ConstellationPersonFieldItemsPage(
              items: [
                ConstellationPersonFieldItem(
                  id: 'page-1',
                  kind: ConstellationFieldTargetKind.request,
                  authorId: 'am',
                  title: 'First page',
                  rootExcerpt: '',
                  status: 0,
                  hidden: false,
                  lastActivityAt: _loadedAt,
                ),
              ],
              nextCursor: 'cursor-2',
            );
          }
          return ConstellationPersonFieldItemsPage(
            items: [
              ConstellationPersonFieldItem(
                id: 'page-2',
                kind: ConstellationFieldTargetKind.request,
                authorId: 'am',
                title: 'Second page',
                rootExcerpt: '',
                status: 0,
                hidden: false,
                lastActivityAt: _loadedAt,
              ),
            ],
          );
        },
      );
      final cubit = await _cubit(itemsPort: port);
      addTearDown(cubit.close);

      await tester.pumpPeopleTagsWidget(
        _app(
          BlocProvider.value(
            value: cubit,
            child: const Scaffold(
              body: ConstellationPersonFieldItemsSection(personId: 'am'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('First page'), findsOneWidget);
      await tester.tap(
        find.byKey(TestIds.key(TestIds.constellationPersonItemsLoadMore)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Second page'), findsOneWidget);
      expect(port.calls.any((c) => c.cursor == 'cursor-2'), isTrue);
    });

    testWidgets(
      'hide action below title keeps a 30-character label readable',
      (tester) async {
        const titleEn = 'abcdefghijklmnopqrstuvwxyz1234';
        const titleRu = 'Тридцать символов в заголовке!';
        expect(titleEn.length, 30);
        expect(titleRu.length, 30);

        Future<void> pumpRow({
          required Locale locale,
          required String title,
          required double panelWidth,
        }) async {
          final port = _authored([
            _item('req-thirty', title: title),
          ]);
          final cubit = await _cubit(itemsPort: port);
          addTearDown(cubit.close);
          await tester.pumpPeopleTagsWidget(
            _app(
              BlocProvider.value(
                value: cubit,
                child: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: panelWidth,
                      child: const SingleChildScrollView(
                        child: ConstellationPersonFieldItemsSection(
                          personId: 'am',
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              locale: locale,
            ),
          );
          await tester.pumpAndSettle();
        }

        void expectTitleReadable(String id) {
          final titleText = _row(id);
          expect(titleText, findsOneWidget);
          final paragraph = tester.renderObject<RenderParagraph>(titleText);
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason:
                'Item title must not ellipsize when the hide action is shown',
          );
        }

        for (final (locale, title, width) in [
          (const Locale('en'), titleEn, kPhoneSurface.width),
          (const Locale('ru'), titleRu, kPhoneSurface.width),
          (const Locale('en'), titleEn, 320.0),
          (const Locale('ru'), titleRu, 320.0),
        ]) {
          await pumpRow(locale: locale, title: title, panelWidth: width);
          expectTitleReadable('req-thirty');
          expect(
            find.byKey(TestIds.key(TestIds.constellationHideFromField)),
            findsOneWidget,
          );
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );

    testWidgets('RU 375×667 panel section does not overflow', (tester) async {
      await usePhoneSurface(tester);
      final port = _FakeItemsPort(
        ({
          required personId,
          required bucket,
          query = '',
          cursor,
        }) async => ConstellationPersonFieldItemsPage(
          items: [
            ConstellationPersonFieldItem(
              id: 'long',
              kind: ConstellationFieldTargetKind.request,
              authorId: 'am',
              title: 'Очень длинное название запроса на помощь с переездом',
              rootExcerpt: '',
              status: 0,
              hidden: false,
              lastActivityAt: _loadedAt,
            ),
          ],
          counts: const ConstellationPersonFieldCounts(
            active: 9,
            closed: 8,
            hidden: 7,
          ),
        ),
      );
      final cubit = await _cubit(itemsPort: port);
      addTearDown(cubit.close);

      await tester.pumpPeopleTagsWidget(
        _app(
          BlocProvider.value(
            value: cubit,
            child: const Scaffold(
              body: SingleChildScrollView(
                child: ConstellationPersonFieldItemsSection(personId: 'am'),
              ),
            ),
          ),
          locale: const Locale('ru'),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('Скрыть'), findsOneWidget);
    });
  });
}
