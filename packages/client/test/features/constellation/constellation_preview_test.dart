import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_post_preview_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_label.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_preview_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_status_marker.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/features/graph/domain/use_case/graph_trust_write_case.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../ui/effect/fake_ui_effect_port.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/field_sheet_checks.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/request_schedule_cases.dart';
import '../../support/routed_test_app.dart';
import 'fixtures/constellation_reference_fixture.dart';

class _StubContextCubit extends Cubit<GraphPersonContextState>
    implements GraphPersonContextCubit {
  @override
  Stream<LazyWriteNotice> get lazyWriteNotices => const Stream.empty();

  @override
  Future<void> retryTrust([GraphTrustRevert? revert]) async {}

  _StubContextCubit() : super(const GraphPersonContextState());

  @override
  final void Function(Profile profile)? onProfilePatched = null;

  @override
  void selectProfile(Profile profile, {required bool intentional}) {}

  @override
  void dismiss() {}

  @override
  Future<void> trustSelected() async {}

  @override
  Future<void> untrustSelected() async {}

  @override
  void clearSelection() {}
}

const _ego = Profile(id: 'ego', displayName: 'Ego');

final class _StubRepository implements ConstellationRepositoryPort {
  _StubRepository([this.field]);
  final ConstellationField? field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async =>
      field ??
      ConstellationField(
        loadedAt: DateTime.utc(2026, 9, 13),
        context: '',
      );
}

Future<ConstellationCubit> _previewCubit([ConstellationField? field]) async {
  final cubit = ConstellationCubit(
    case_: ConstellationStoreFixture(
      _StubRepository(field),
      accountId: 'ego',
    ).store,
    viewer: _ego,
    loadOnCreate: false,
  );
  await cubit.load();
  return cubit;
}

const _forbiddenFragments = <String>[
  'from ',
  'via ',
  ' shared',
  ' has not seen',
  'recommended',
  'top',
  'trending',
];

ConstellationRequest _request({
  required String id,
  int status = 0,
  ConstellationHeldState held = ConstellationHeldState.none,
  String title = 'Borrow a drill',
  DateTime? startAt,
  List<String> needs = const [],
}) {
  return ConstellationRequest(
    id: id,
    authorId: 'author',
    title: title,
    status: status,
    startAt: startAt,
    isMine: held == ConstellationHeldState.mine,
    viewerHasActiveHelpOffer: held == ConstellationHeldState.offered,
    viewerIsRoomParticipant: held == ConstellationHeldState.participant,
    viewerHasForwardEdge: held == ConstellationHeldState.forwarded,
  );
}

Future<void> _pumpPreview(
  WidgetTester tester, {
  required ConstellationRequest request,
  String connectionThroughName = 'Bob',
}) => _pumpPreviewSheet(
  tester,
  ConstellationRequestPreviewSheet(
    request: request,
    authorDisplayName: 'Ann',
    connectionThroughName: connectionThroughName,
    onOpen: () {},
    onClose: () {},
    now: DateTime.utc(2026, 9, 13, 12),
  ),
);

Future<void> _pumpPreviewSheet(
  WidgetTester tester,
  Widget sheet, {
  Locale locale = const Locale('en'),
  double? innerHeight,
  ConstellationField? field,
}) async {
  final cubit = await _previewCubit(field);
  addTearDown(cubit.close);
  await tester.pumpPeopleTagsWidget(
    routedTestApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: BlocProvider<ConstellationCubit>.value(
          value: cubit,
          child: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 320,
                    maxHeight: innerHeight == null
                        ? 600
                        : innerHeight + context.tt.cardPadding.vertical,
                  ),
                  child: sheet,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<String> _allRenderedStrings(WidgetTester tester) {
  final values = <String>[];
  for (final element in find.byType(Text).evaluate()) {
    final data = element.widget as Text;
    final text = data.data;
    if (text != null && text.isNotEmpty) {
      values.add(text);
    }
  }
  return values;
}

void _assertNoForbiddenCopy(Iterable<String> strings) {
  final l10n = lookupL10n(const Locale('en'));
  for (final value in strings) {
    if (value == l10n.constellationHideFromField ||
        value == l10n.constellationPinTarget ||
        value == l10n.constellationUnpinTarget) {
      continue;
    }
    final lower = value.toLowerCase();
    for (final fragment in _forbiddenFragments) {
      expect(
        lower.contains(fragment),
        isFalse,
        reason: 'Forbidden fragment "$fragment" in "$value"',
      );
    }
  }
}

Finder _previewHeader(Finder sheet, String title) {
  final header = find.descendant(
    of: sheet,
    matching: find.byType(TenturaSheetHeader),
  );
  expect(header, findsOneWidget);
  expect(
    find.descendant(of: header, matching: find.text(title)),
    findsOneWidget,
  );
  return header;
}

Finder _previewClose(WidgetTester tester, Finder header) {
  final close = find.descendant(
    of: header,
    matching: find.byType(TenturaDismissButton),
  );
  expect(close, findsOneWidget);
  final size = tester.getSize(close);
  expect(size.width, greaterThanOrEqualTo(48));
  expect(size.height, greaterThanOrEqualTo(48));
  return close;
}

void _expectPreviewGeometry(WidgetTester tester, Finder sheet, Finder action) {
  expect(tester.getRect(sheet), const Rect.fromLTRB(27.5, 33.5, 347.5, 633.5));
  final header = find.descendant(
    of: sheet,
    matching: find.byType(TenturaSheetHeader),
  );
  expect(
    tester.getRect(action).top,
    greaterThan(tester.getRect(header).bottom),
  );
  expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
  expect(action.hitTestable(), findsOneWidget);
}

const _author = ConstellationPerson(id: 'am', displayName: 'Анна Волкова');
const _longTitle =
    'Нужна помощь с переносом коробок и мебели из старого '
    'дома в новую квартиру на другом конце города';

Finder _inPreview(bool post, Finder matching) =>
    find.descendant(of: _sheet(post), matching: matching);

Future<ConstellationCubit> _pumpSelectedItem(
  WidgetTester tester, {
  ConstellationRequest? request,
  ConstellationPost? post,
  Size size = kPhoneSurface,
  Locale locale = const Locale('en'),
}) async {
  final now = DateTime.now().toUtc();
  final cubit = await _previewCubit(
    ConstellationField(
      loadedAt: now,
      context: '',
      peers: const [_author],
      edges: const [
        ConstellationTrustEdgeEntity(src: 'ego', dst: 'am', tier: 1),
      ],
      directContactIds: const ['am'],
      requests: [?request],
      posts: [?post],
    ),
  );
  addTearDown(cubit.close);
  await pumpConstellationBody(
    tester,
    cubit,
    size: size,
    locale: locale,
    disableAnimations: true,
  );
  cubit.selectRequest(request?.id ?? post!.id);
  await tester.pumpAndSettle();
  expect(_sheet(post != null), findsOneWidget);
  expect(tester.takeException(), isNull);
  return cubit;
}

Future<void> _exerciseActionablePreview(
  WidgetTester tester, {
  required bool post,
  required Size size,
  required Locale locale,
}) async {
  final navigator = registerFakeAppNavigator();
  final cubit = await _pumpSelectedItem(
    tester,
    request: post
        ? null
        : _request(id: _previewId, title: _longTitle).copyWith(authorId: 'am'),
    post: post
        ? ConstellationPost(
            id: _previewId,
            authorId: 'am',
            rootExcerpt: _longTitle,
            lastActivityAt: DateTime.now().toUtc(),
          )
        : null,
    size: size,
    locale: locale,
  );
  final strings = lookupL10n(locale);
  final open = _inPreview(
    post,
    find.text(post ? strings.constellationOpenPost : strings.openBeacon),
  );
  final scale = cubit.graphController.cameraScale;
  expect(open.hitTestable(), findsOneWidget);
  await tester.tap(open.hitTestable());
  await tester.pumpAndSettle();
  expect(navigator.named('openBeacon'), [
    const NavIntent('openBeacon', {'id': _previewId}),
  ]);
  expect(cubit.state.selectedRequestId, _previewId);
  expect(cubit.graphController.cameraScale, scale);
  expect(_sheet(post), findsOneWidget);
  expect(open.hitTestable(), findsOneWidget);

  final avatar = _inPreview(post, find.byType(TenturaAvatar));
  expect(avatar.hitTestable(), findsOneWidget);
  final avatarWidget = tester.widget<TenturaAvatar>(avatar);
  expect(avatarWidget.profile.id, 'am');
  final accessibleName = strings.avatarOpenProfile(_author.displayName!);
  final authorButton = _inPreview(post, find.bySemanticsLabel(accessibleName));
  expect(authorButton, findsWidgets);
  expect(
    tester
        .getSemantics(authorButton.first)
        .getSemanticsData()
        .hasAction(SemanticsAction.tap),
    isTrue,
  );
  await tester.tap(avatar);
  await tester.pumpAndSettle();
  expect(navigator.named('openProfile'), [
    const NavIntent('openProfile', {'id': 'am'}),
  ]);
}

void main() {
  group('Actionable Field preview', () {
    for (final (size, locale) in [
      for (final locale in [const Locale('en'), const Locale('ru')])
        for (final size in [const Size(320, 568), kPhoneSurface])
          (size, locale),
    ]) {
      for (final post in [false, true]) {
        final language = locale.languageCode;
        final kind = post ? 'Post' : 'Request';
        final width = size.width.toInt();
        testWidgets(
          '$kind first stop fits $width px in $language without scrolling',
          (
            tester,
          ) async {
            final strings = lookupL10n(locale);
            await _pumpSelectedItem(
              tester,
              size: size,
              locale: locale,
              request: post
                  ? null
                  : _request(
                      id: _previewId,
                      title: _longTitle,
                    ).copyWith(authorId: 'am'),
              post: post
                  ? ConstellationPost(
                      id: _previewId,
                      authorId: 'am',
                      rootExcerpt: _longTitle,
                      lastActivityAt: DateTime.now().toUtc(),
                    )
                  : null,
            );
            expect(_inPreview(post, find.text(_longTitle)), findsOneWidget);
            final open = _inPreview(
              post,
              find.text(
                post ? strings.constellationOpenPost : strings.openBeacon,
              ),
            );
            expect(open.hitTestable(), findsOneWidget);
            expect(_inPreview(post, find.byType(Image)), findsNothing);
            expect(_inPreview(post, find.byType(TenturaPhoto)), findsNothing);
            expect(
              _inPreview(
                post,
                find.textContaining(
                  RegExp(
                    r'\b(assisted|shared)\b|помогал[аи]?|поделил(?:ся|ась|ись)',
                    caseSensitive: false,
                  ),
                ),
              ),
              findsNothing,
            );
            for (final scrollable in tester.stateList<ScrollableState>(
              _inPreview(post, find.byType(Scrollable)),
            )) {
              expect(scrollable.position.pixels, 0);
              expect(scrollable.position.maxScrollExtent, 0);
            }
            expect(
              _inPreview(post, find.byType(TenturaAvatar)).hitTestable(),
              findsOneWidget,
            );
          },
        );
        testWidgets(
          '$kind Open restores Field selection and the named avatar opens its profile at $width px in $language',
          (tester) => _exerciseActionablePreview(
            tester,
            post: post,
            size: size,
            locale: locale,
          ),
        );
      }
    }

    for (final (held, status) in [
      for (final status in [0, 7, 8])
        for (final held in ConstellationHeldState.values) (held, status),
    ]) {
      testWidgets(
        'Request Open leaves work in detail for ${held.name}, '
        '${const {0: 'open', 7: 'needs more help', 8: 'enough help'}[status]}',
        (tester) async {
          final navigator = registerFakeAppNavigator();
          final strings = lookupL10n(const Locale('en'));
          final request = _request(id: _previewId, held: held, status: status);
          await _pumpSelectedItem(
            tester,
            size: const Size(1024, 800),
            request: held == ConstellationHeldState.mine
                ? request.copyWith(authorId: 'ego')
                : request.copyWith(authorId: 'am'),
          );
          final open = _inPreview(false, find.text(strings.openBeacon));
          expect(open, findsOneWidget);
          expect(open.hitTestable(), findsOneWidget);
          await tester.tap(open);
          await tester.pumpAndSettle();
          expect(navigator.named('openBeacon'), [
            const NavIntent('openBeacon', {'id': _previewId}),
          ]);
          for (final action in [
            strings.labelOfferHelp,
            strings.beaconOfferHelpAsBackup,
            strings.beaconCtaEditHelpOffer,
            strings.labelForward,
          ]) {
            expect(_inPreview(false, find.text(action)), findsNothing);
          }
          Finder action(String id) =>
              _inPreview(false, find.byKey(TestIds.key(id)));
          expect(action(TestIds.constellationPinTarget), findsOneWidget);
          expect(
            action(TestIds.constellationHideFromField),
            held == ConstellationHeldState.mine ||
                    held == ConstellationHeldState.participant
                ? findsNothing
                : findsOneWidget,
          );
        },
      );
    }

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets('undated Request shows its status but no When in '
          '${locale.languageCode}', (tester) async {
        final strings = lookupL10n(locale);
        final request = _request(id: _previewId);
        await _pumpPreviewSheet(
          tester,
          ConstellationRequestPreviewSheet(
            request: request,
            authorDisplayName: _author.displayName!,
            onOpen: () {},
          ),
          locale: locale,
        );
        expect(find.text(request.title), findsOneWidget);
        expect(find.byType(ConstellationRequestStatusMarker), findsOneWidget);
        expect(
          find.textContaining(
            RegExp(
              '^${RegExp.escape(strings.constellationPreviewWhenTitle)}\$',
              caseSensitive: false,
            ),
          ),
          findsNothing,
        );
        expect(
          find.text(locale.languageCode == 'ru' ? 'Не указано' : 'Unspecified'),
          findsNothing,
        );
      });
    }

    for (final expires in [false, true]) {
      testWidgets('Post ${expires ? 'with' : 'without'} an expiration keeps '
          'Open and its Field actions beside the author', (tester) async {
        final strings = lookupL10n(const Locale('en'));
        final now = DateTime.now().toUtc();
        RelativeTimestampTicker.debugClock = () => now;
        addTearDown(() => RelativeTimestampTicker.debugClock = null);
        final navigator = registerFakeAppNavigator();
        final cubit = await _pumpSelectedItem(
          tester,
          size: const Size(1024, 800),
          post: ConstellationPost(
            id: _previewId,
            authorId: 'am',
            rootExcerpt: 'Workshop notes',
            lastActivityAt: now,
            expiresAt: expires ? now.add(const Duration(hours: 3)) : null,
          ),
        );
        try {
          final open = _inPreview(
            true,
            find.text(strings.constellationOpenPost),
          );
          expect(open.hitTestable(), findsOneWidget);
          await tester.tap(open);
          await tester.pumpAndSettle();
          expect(navigator.named('openBeacon'), [
            const NavIntent('openBeacon', {'id': _previewId}),
          ]);
          expect(
            find.byKey(const Key('constellation.post_preview.lifetime')),
            expires ? findsOneWidget : findsNothing,
          );
          for (final action in [
            strings.labelOfferHelp,
            strings.beaconOfferHelpAsBackup,
            strings.beaconCtaEditHelpOffer,
            strings.labelForward,
          ]) {
            expect(_inPreview(true, find.text(action)), findsNothing);
          }
          for (final id in [
            TestIds.constellationPinTarget,
            TestIds.constellationHideFromField,
          ]) {
            expect(
              _inPreview(true, find.byKey(TestIds.key(id))),
              findsOneWidget,
            );
          }
          expect(
            _inPreview(true, find.byType(TenturaAvatar)).hitTestable(),
            findsOneWidget,
          );
        } finally {
          await cubit.close();
        }
      });
    }

    for (final post in [false, true]) {
      testWidgets(
        'a ${post ? 'Post' : 'Request'} found through Field search has '
        'a preview even when it was not in the original snapshot',
        (tester) async {
          final navigator = registerFakeAppNavigator();
          final cubit = await _previewCubit(
            ConstellationField(
              loadedAt: DateTime.now().toUtc(),
              context: '',
              peers: const [_author],
              directContactIds: const ['am'],
              edges: const [
                ConstellationTrustEdgeEntity(src: 'ego', dst: 'am', tier: 1),
              ],
            ),
          );
          addTearDown(cubit.close);
          await pumpConstellationBody(
            tester,
            cubit,
            size: const Size(1024, 800),
            locale: const Locale('en'),
            disableAnimations: true,
          );
          const title = 'Weekend workshop supplies';
          expect(cubit.requestById(_previewId), isNull);
          expect(cubit.postById(_previewId), isNull);
          cubit.focusFieldSearchBeacon(
            beaconId: _previewId,
            authorId: 'am',
            insets: EdgeInsets.zero,
            hidden: false,
            title: title,
            isPost: post,
          );
          await tester.pumpAndSettle();
          final strings = lookupL10n(const Locale('en'));
          expect(_inPreview(post, find.text(title)), findsOneWidget);
          expect(_inPreview(post, find.byType(Image)), findsNothing);
          expect(navigator.named('openBeacon'), isEmpty);
          final open = _inPreview(
            post,
            find.text(
              post ? strings.constellationOpenPost : strings.openBeacon,
            ),
          );
          await tester.tap(open.hitTestable());
          await tester.pumpAndSettle();
          expect(navigator.named('openBeacon'), [
            const NavIntent('openBeacon', {'id': _previewId}),
          ]);
          expect(_inPreview(post, find.byType(TenturaAvatar)), findsOneWidget);
        },
      );
    }

    testWidgets('Request preview uses only the authorized cropped thumbnail', (
      tester,
    ) async {
      const thumb = ImageEntity(id: 'field-thumb', authorId: 'am');
      const full = ImageEntity(id: 'field-cover', authorId: 'am');
      final request = _request(id: _previewId).copyWith(coverImage: full);
      for (final cover in [null, thumb]) {
        await _pumpPreviewSheet(
          tester,
          ConstellationRequestPreviewSheet(
            request: request.copyWith(coverThumb: cover),
            authorDisplayName: _author.displayName!,
            onOpen: () {},
          ),
        );
        final images = _inPreview(false, find.byType(Image));
        expect(images, cover == null ? findsNothing : findsOneWidget);
        if (cover == null) {
          expect(_inPreview(false, find.byType(TenturaPhoto)), findsNothing);
        } else {
          final provider = tester.widget<Image>(images).image;
          expect(
            provider is ResizeImage ? provider.imageProvider : provider,
            serverImageProvider(Beacon.empty.urlForImage(thumb)),
          );
        }
      }
    });
  });

  group('Field preview frame', () {
    for (final post in [true, false]) {
      for (final height in [167.0, 168.0, 169.0]) {
        testWidgets(
          '${post ? 'Post' : 'Request'} footer ${height >= 168 ? 'pins' : 'scrolls with the body'} at $height logical pixels',
          (tester) async {
            await exercisePreviewFooter(tester, post: post, height: height);
          },
        );
      }
      testWidgets(
        'opens the ${post ? 'Post' : 'Request'} preview from its Field node',
        (tester) async {
          final cubit = await _previewCubit(
            ConstellationField(
              loadedAt: DateTime.now().toUtc(),
              context: '',
              peers: const [ConstellationPerson(id: 'am', displayName: 'Анна')],
              edges: const [
                ConstellationTrustEdgeEntity(src: 'ego', dst: 'am', tier: 1),
              ],
              directContactIds: const ['am'],
              requests: post
                  ? []
                  : [
                      const ConstellationRequest(
                        id: _previewId,
                        authorId: 'am',
                        title: 'Починить забор',
                        status: 0,
                      ),
                    ],
              posts: post
                  ? [
                      ConstellationPost(
                        id: _previewId,
                        authorId: 'am',
                        rootExcerpt: 'Собрание во дворе',
                        lastActivityAt: DateTime.now().toUtc(),
                      ),
                    ]
                  : [],
            ),
          );
          addTearDown(cubit.close);
          await pumpConstellationBody(
            tester,
            cubit,
            size: kPhoneSurface,
            disableAnimations: true,
          );
          final node = find.byKey(TestIds.key(TestIds.graphNode(_previewId)));
          expect(node, findsOneWidget);
          expect(node.hitTestable(), findsOneWidget);
          await tester.tap(node);
          await tester.pumpAndSettle();
          final sheet = _sheet(post);
          expect(sheet, findsOneWidget);
          expect(
            _sharedPreviewFrame(post),
            findsOneWidget,
          );
        },
      );
      testWidgets(
        '${post ? 'Post' : 'Request'} preserves keyed phone controls and their layout',
        (tester) async {
          await exercisePreviewControls(tester, post: post);
        },
      );
    }
  });

  final l10n = lookupL10n(const Locale('en'));
  const ru = Locale('ru');
  final russian = lookupL10n(ru);

  testWidgets(
    'post preview header keeps the lifetime and Open chat in place and dismisses once',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final now = DateTime.utc(2026, 9, 13, 12);
      RelativeTimestampTicker.debugClock = () => now;
      addTearDown(() => RelativeTimestampTicker.debugClock = null);
      var closes = 0;
      await _pumpPreviewSheet(
        tester,
        ConstellationPostPreviewSheet(
          post: ConstellationPost(
            id: 'Bpost',
            authorId: 'author',
            rootExcerpt: 'Собрание во дворе',
            lastActivityAt: now,
            expiresAt: now.add(const Duration(hours: 3)),
          ),
          authorDisplayName: 'Анна',
          onOpen: () {},
          onClose: () => closes++,
        ),
        locale: ru,
      );

      final sheet = find.byKey(const Key('constellation.post_preview'));
      expect(sheet, findsOneWidget);
      expect(
        find.byKey(const Key('constellation.post_preview.lifetime')),
        findsOneWidget,
      );
      final open = find.widgetWithText(
        FilledButton,
        russian.constellationOpenPost,
      );
      _expectPreviewGeometry(tester, sheet, open);
      final header = _previewHeader(sheet, russian.postCreateMenuPost);
      final close = _previewClose(tester, header);
      await tester.tap(close);
      await tester.pump();
      expect(closes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final hasClose in [true, false]) {
    testWidgets(
      hasClose
          ? 'request preview header keeps status before Close and the primary action in place'
          : 'request preview header omits Close without a callback',
      (tester) async {
        await usePhoneSurface(tester);
        var closes = 0;
        await _pumpPreviewSheet(
          tester,
          ConstellationRequestPreviewSheet(
            request: _request(id: 'Brequest', title: '  Починить забор  '),
            authorDisplayName: 'Анна',
            onOpen: () {},
            onShowForwardTreeOnField: () {},
            onClose: hasClose ? () => closes++ : null,
            now: DateTime.utc(2026, 9, 13, 12),
          ),
          locale: ru,
        );

        final sheet = find.byKey(const Key('constellation.request_preview'));
        final primary = find.byKey(
          const Key('constellation.request_preview.primary'),
        );
        expect(sheet, findsOneWidget);
        expect(primary, findsOneWidget);
        expect(
          find.byKey(const Key('constellation.request_preview.forward_tree')),
          findsOneWidget,
        );
        _expectPreviewGeometry(tester, sheet, primary);
        if (!hasClose) {
          expect(
            find.descendant(
              of: sheet,
              matching: find.byType(TenturaDismissButton),
            ),
            findsNothing,
          );
          expect(
            find.descendant(of: sheet, matching: find.byIcon(Icons.close)),
            findsNothing,
          );
        }
        final header = _previewHeader(sheet, 'Починить забор');
        final status = find.descendant(
          of: header,
          matching: find.byType(ConstellationRequestStatusMarker),
        );
        expect(status, findsOneWidget);
        if (hasClose) {
          final close = _previewClose(tester, header);
          expect(
            tester.getRect(status).right,
            lessThanOrEqualTo(tester.getRect(close).left),
          );
          expect(
            tester.getRect(status).bottom,
            greaterThan(tester.getRect(close).top),
          );
          expect(
            tester.getRect(status).top,
            lessThan(tester.getRect(close).bottom),
          );
          await tester.tap(close);
          await tester.pump();
          expect(closes, 1);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  // #458: Pin was a full-width filled button, the same weight as the
  // primary action; it is a secondary (outlined or text) button whose
  // tooltip explains anchoring.
  group('Pin weight', () {
    Finder pinButton() =>
        find.byKey(TestIds.key(TestIds.constellationPinTarget));

    Iterable<Widget> filledInPreview() => find
        .descendant(
          of: find.byType(ConstellationRequestPreviewSheet),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        )
        .evaluate()
        .map((e) => e.widget);

    testWidgets('Pin is a secondary button, not a filled one', (
      tester,
    ) async {
      await _pumpSelectedItem(tester, request: _request(id: 'new'));

      expect(pinButton(), findsOneWidget);
      final pin = tester.widget(pinButton());
      expect(
        pin,
        isNot(isA<FilledButton>()),
        reason: 'Pin must not carry primary (filled) weight',
      );
      expect(
        pin is OutlinedButton || pin is TextButton,
        isTrue,
        reason: 'Pin is an outlined or text button, got ${pin.runtimeType}',
      );
      // Guard: the primary action keeps its filled weight and is the only
      // filled button on the sheet.
      final filled = filledInPreview().toList();
      expect(filled, hasLength(1));
      expect(
        find.descendant(
          of: find.byWidget(filled.single),
          matching: find.text(l10n.openBeacon),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Pin has a tooltip explaining anchoring', (tester) async {
      await _pumpPreview(tester, request: _request(id: 'new'));

      final tooltip = find.ancestor(
        of: pinButton(),
        matching: find.byType(Tooltip),
      );
      expect(tooltip, findsWidgets);
      final message = tester.widget<Tooltip>(tooltip.first).message;
      expect(message, isNotNull);
      expect(message!.trim(), isNotEmpty);
      expect(
        message,
        isNot(l10n.constellationPinTarget),
        reason: 'the tooltip explains what pinning does, not just "Pin"',
      );
    });
  });

  testWidgets('header is the title and no capability is named', (
    tester,
  ) async {
    await _pumpPreview(
      tester,
      request: _request(
        id: 'couch',
        title: 'Move a couch',
        needs: const ['transport', 'physical_help'],
      ),
    );

    expect(find.text('Move a couch'), findsOneWidget);
    for (final need in [
      if (l10n.localeName == 'ru') 'Транспорт' else 'Transport',
      if (l10n.localeName == 'ru') 'Физическая помощь' else 'Physical help',
    ]) {
      expect(find.textContaining(need), findsNothing);
    }
  });

  testWidgets('Field preview uses the Open lifecycle label', (tester) async {
    await _pumpPreview(tester, request: _request(id: 'open'));
    expect(find.text(l10n.constellationRequestStatusOpen), findsOneWidget);
  });

  group('Request schedule display', () {
    for (final example in requestScheduleCases) {
      testWidgets('Field preview: ${example.name}', (tester) async {
        await _pumpPreviewSheet(
          tester,
          ConstellationRequestPreviewSheet(
            request: ConstellationRequest(
              id: 'ladder',
              authorId: 'author',
              title: 'Borrow a ladder',
              status: example.status.smallintValue,
              startAt: example.startAt,
              endAt: example.endAt,
              deadlineDate: example.deadlineDate,
            ),
            authorDisplayName: 'Ann',
            now: example.now,
          ),
        );

        expect(find.text('Borrow a ladder'), findsOneWidget);
        final label = find.text(example.schedule, findRichText: true);
        expect(label, findsOneWidget);
        if (example.quiet) {
          final context = tester.element(label);
          expect(
            tester.renderObject<RenderParagraph>(label).text.style?.color,
            isNot(
              isIn([
                Theme.of(context).colorScheme.error,
                context.tt.danger,
                context.tt.warn,
              ]),
            ),
            reason: 'A historical or absolute date is not an overdue warning.',
          );
          expect(find.text('Deadline passed'), findsNothing);
          expect(find.textContaining('due in'), findsNothing);
        }
      });
    }
  });

  group('forbidden copy', () {
    testWidgets('preview sheet renders no forbidden strings', (tester) async {
      await _pumpPreview(
        tester,
        request: _request(
          id: 'r1',
          status: 8,
          startAt: DateTime.utc(2026, 9, 13, 18),
        ),
      );

      _assertNoForbiddenCopy(_allRenderedStrings(tester));
      expect(
        find.text(l10n.constellationConnectionLabel('Bob')),
        findsOneWidget,
      );
      expect(find.text(l10n.constellationNotReferral), findsOneWidget);
    });

    test('request label text and annotation contain no forbidden strings', () {
      final request = _request(
        id: 'r1',
        status: 8,
        held: ConstellationHeldState.offered,
        startAt: DateTime.utc(2026, 9, 13, 18),
      );
      _assertNoForbiddenCopy([
        constellationRequestLabelText(
          l10n,
          request,
          now: DateTime.utc(2026, 9, 13, 12),
        ),
        ?constellationHeldAnnotation(l10n, request),
      ]);
    });
  });

  group('held request annotation', () {
    testWidgets('held request preview shows annotation and stays visible', (
      tester,
    ) async {
      await _pumpPreview(
        tester,
        request: _request(id: 'held', held: ConstellationHeldState.offered),
      );

      expect(find.textContaining('Borrow a drill'), findsOneWidget);
      expect(find.text(l10n.constellationHeldOffered), findsOneWidget);
    });

    testWidgets('person panel lists held request annotated, not hidden', (
      tester,
    ) async {
      final request = _request(
        id: 'held',
        held: ConstellationHeldState.participant,
      );
      var expanded = false;

      await tester.pumpPeopleTagsWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<GraphPersonContextCubit>(
                  create: (_) => _StubContextCubit(),
                ),
                BlocProvider<ScreenCubit>(
                  create: (_) => ScreenCubit(FakeUiEffectPort()),
                ),
              ],
              child: StatefulBuilder(
                builder: (context, setState) => Scaffold(
                  body: GraphPersonContextPanel(
                    profile: const Profile(id: 'peer', displayName: 'Peer'),
                    focusedNode: const UserNode(
                      user: Profile(id: 'peer', displayName: 'Peer'),
                    ),
                    discoverableRequests: [request],
                    requestsExpanded: expanded,
                    onToggleRequestsExpanded: () {
                      setState(() => expanded = !expanded);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.text(l10n.constellationPersonShowRequests(1)),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('constellation.person_expand')));
      await tester.pump();

      expect(find.textContaining('Borrow a drill'), findsOneWidget);
      expect(find.text(l10n.constellationHeldParticipant), findsOneWidget);
    });
  });

  group('connection path', () {
    test('first-hop peer id skips direct authors', () {
      expect(
        constellationConnectionThroughPeerId(
          egoId: 'ego',
          authorId: 'ann',
          parent: const {'ann': 'ego'},
        ),
        isNull,
      );
      expect(
        constellationConnectionThroughPeerId(
          egoId: 'ego',
          authorId: 'carol',
          parent: const {'carol': 'bob', 'bob': 'ego'},
        ),
        'bob',
      );
    });
  });
}

const _previewLocale = Locale('ru');
const _previewId = 'preview';
final _previewNow = DateTime.utc(2026, 9, 13, 12);
Finder _sheet(bool post) =>
    find.byKey(Key('constellation.${post ? 'post' : 'request'}_preview'));
Finder _sharedPreviewFrame(bool post) => sheetPart(
  'ConstellationPreviewSheetFrame',
  find.byType(
    post ? ConstellationPostPreviewSheet : ConstellationRequestPreviewSheet,
  ),
);
Finder _leadingAction(bool post) => post
    ? find.widgetWithText(
        FilledButton,
        lookupL10n(_previewLocale).constellationOpenPost,
      )
    : find.byKey(const Key('constellation.request_preview.primary'));

Future<void> exercisePreviewFooter(
  WidgetTester tester, {
  required bool post,
  required double height,
  Future<void> Function(WidgetTester, Offset, double)? scroll,
  Future<void> Function(WidgetTester, Finder)? tapAction,
}) async {
  await usePhoneSurface(tester);
  var opens = 0;
  await _pumpPreviewSheet(
    tester,
    post
        ? ConstellationPostPreviewSheet(
            post: ConstellationPost(
              id: _previewId,
              authorId: 'am',
              rootExcerpt: List.filled(12, 'Собрание во дворе').join(' '),
              coverThumb: const ImageEntity(id: 'thumb', authorId: 'am'),
              lastActivityAt: _previewNow,
            ),
            authorDisplayName: 'Анна',
            onOpen: () => opens++,
            onClose: () {},
          )
        : ConstellationRequestPreviewSheet(
            request: _request(
              id: _previewId,
              title: 'Починить забор',
              needs: ['tools'],
            ),
            authorDisplayName: 'Анна',
            connectionThroughName: 'Борис',
            onOpen: () => opens++,
            onClose: () {},
            now: _previewNow,
          ),
    locale: _previewLocale,
    innerHeight: height,
  );
  expect(_sheet(post), findsOneWidget);
  final primary = _leadingAction(post);
  final header = find.byType(TenturaSheetHeader);
  final viewport = find.ancestor(of: header, matching: find.byType(Scrollable));
  final footerViewport = find.ancestor(
    of: primary,
    matching: find.byType(Scrollable),
  );
  expect(viewport, findsOneWidget);
  expect(footerViewport, findsOneWidget);
  final pinned = height >= 168;
  expect(
    identical(tester.element(viewport), tester.element(footerViewport)),
    !pinned,
  );
  final initialAction = tester.getRect(primary);
  final initialHeader = tester.getTopLeft(header);
  expect(primary.hitTestable(), pinned ? findsOneWidget : findsNothing);
  if (!pinned) {
    expect(initialAction.top, greaterThan(tester.getRect(viewport).bottom));
  }
  if (scroll != null) {
    await scroll(
      tester,
      tester.getCenter(viewport),
      pinned ? 38 : initialAction.center.dy - tester.getCenter(viewport).dy,
    );
    expect(tester.getTopLeft(header).dy, lessThan(initialHeader.dy));
    if (pinned) expect(tester.getRect(primary), initialAction);
    expect(primary.hitTestable(), findsOneWidget);
    await tapAction!(tester, primary);
    expect(opens, 1);
  }
  expect(tester.takeException(), isNull);
  expect(_sharedPreviewFrame(post), findsOneWidget);
}

Future<void> exercisePreviewControls(
  WidgetTester tester, {
  required bool post,
  Future<void> Function(WidgetTester, Finder)? tapAction,
}) async {
  await usePhoneSurface(tester);
  RelativeTimestampTicker.debugClock = () => _previewNow;
  addTearDown(() => RelativeTimestampTicker.debugClock = null);
  final taps = <String>[];
  final request = _request(id: _previewId, title: 'Починить забор');
  final postItem = ConstellationPost(
    id: _previewId,
    authorId: 'am',
    rootExcerpt: 'Собрание во дворе',
    lastActivityAt: _previewNow,
    expiresAt: _previewNow.add(const Duration(hours: 3)),
  );
  await _pumpPreviewSheet(
    tester,
    post
        ? ConstellationPostPreviewSheet(
            post: postItem,
            authorDisplayName: 'Анна',
            onOpen: () => taps.add('open'),
            onClose: () => taps.add('close'),
            onOpenParticipants: () => taps.add('participants'),
            onOpenForwardedThrough: () => taps.add('forwarded'),
          )
        : ConstellationRequestPreviewSheet(
            request: request,
            authorDisplayName: 'Анна',
            onOpen: () => taps.add('open'),
            onClose: () => taps.add('close'),
            onShowForwardTreeOnField: () => taps.add('tree'),
            onOpenParticipants: () => taps.add('participants'),
            onOpenForwardedThrough: () => taps.add('forwarded'),
            now: _previewNow,
          ),
    locale: _previewLocale,
    field: ConstellationField(
      loadedAt: _previewNow,
      context: '',
      peers: const [
        ConstellationPerson(id: 'am', displayName: 'Анна'),
        ConstellationPerson(id: 'bm', displayName: 'Борис'),
      ],
      requests: post ? [] : [request],
      posts: post ? [postItem] : [],
      memberWebs: const [
        ConstellationMemberWeb(
          beaconId: _previewId,
          personId: 'am',
          state: ConstellationMemberWebState.inside,
        ),
        ConstellationMemberWeb(
          beaconId: _previewId,
          personId: 'bm',
          state: ConstellationMemberWebState.forwarded,
        ),
      ],
    ),
  );
  final sheet = _sheet(post);
  final header = find.byType(TenturaSheetHeader);
  final actions = <String, Finder>{
    'open': _leadingAction(post),
    'participants': find.byKey(
      const Key('constellation.field_preview.participants'),
    ),
    'forwarded': find.byKey(const Key('constellation.field_preview.forwarded')),
    if (!post)
      'tree': find.byKey(
        const Key('constellation.request_preview.forward_tree'),
      ),
    'close': find.byType(TenturaDismissButton),
  };
  if (post) {
    expect(
      find.byKey(const Key('constellation.post_preview.lifetime')),
      findsOneWidget,
    );
  }
  final pin = find.byKey(TestIds.key(TestIds.constellationPinTarget));
  final hide = find.byKey(TestIds.key(TestIds.constellationHideFromField));
  expect(pin, findsOneWidget);
  expect(hide, findsOneWidget);
  final sheetRect = tester.getRect(sheet);
  expect(sheetRect, const Rect.fromLTRB(27.5, 33.5, 347.5, 633.5));
  for (final control in [header, ...actions.values, pin, hide]) {
    final bounds = tester.getRect(control);
    expect(sheetRect.contains(bounds.topLeft), isTrue);
    expect(sheetRect.contains(bounds.bottomRight), isTrue);
    if (control != header) expect(control.hitTestable(), findsOneWidget);
  }
  _previewClose(tester, header);
  Rect bounds(String action) => tester.getRect(actions[action]!);
  expect(tester.getRect(header).bottom, lessThan(bounds('participants').top));
  expect(bounds('participants').bottom, lessThan(bounds('forwarded').top));
  expect(bounds('forwarded').bottom, lessThan(bounds('open').top));
  if (!post) expect(bounds('open').bottom, lessThan(bounds('tree').top));
  final last = bounds(post ? 'open' : 'tree');
  expect(last.bottom, lessThan(tester.getRect(pin).top));
  expect(last.bottom, lessThan(tester.getRect(hide).top));
  expect(tester.getRect(pin).right, lessThan(tester.getRect(hide).left));
  for (final action in actions.values) {
    expect(action.hitTestable(), findsOneWidget);
    if (tapAction == null) {
      await tester.tap(action);
    } else {
      await tapAction(tester, action);
    }
    await tester.pump();
  }
  expect(taps, actions.keys.toList());
  expect(tester.takeException(), isNull);
  expect(_sharedPreviewFrame(post), findsOneWidget);
}
