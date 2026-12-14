import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_capabilities.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_child_group.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_owner_summary.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_page.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_summary.dart';
import 'package:tentura_root/domain/entity/beacon_parent_reference.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/beacon_write_port.dart';
import 'package:tentura/domain/use_case/beacon_hierarchy_case.dart';
import 'package:tentura/features/beacon/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura/features/beacon/domain/port/beacon_hierarchy_repository_port.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_child_request_card.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_child_requests_section.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_hierarchy_parent_link.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

import '../../domain/use_case/fake_beacon_hierarchy_ports.dart';
import '../../support/beacon_create_case_factory.dart';
import '../../support/notice_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';

class _NoopBeaconWritePort implements BeaconWritePort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopImageRepo implements ImageRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BeaconHierarchyCase _hierarchyCase(BeaconHierarchyRepositoryPort port) =>
    buildBeaconHierarchyCaseForTest(
      port,
      createCase: buildBeaconCreateCase(
        beacons: _NoopBeaconWritePort(),
        images: _NoopImageRepo(),
      ),
      beacons: _NoopBeaconWritePort(),
      commandStore: InMemoryBeaconChildCommandStore(),
    );

BeaconHierarchySummary _summary({
  String id = 'child-1',
  String title = 'Child title',
  bool tombstone = false,
}) => BeaconHierarchySummary(
  beaconId: id,
  title: title,
  status: BeaconStatus.open,
  publishedAt: DateTime.utc(2026, 1, 1),
  isTombstone: tombstone,
  owner: const BeaconHierarchyOwnerSummary(
    id: 'owner-1',
    displayName: 'Owner',
  ),
);

BeaconViewState _beaconState({bool terminal = false}) {
  final now = DateTime.utc(2026, 1, 1);
  return BeaconViewState(
    beacon: Beacon(
      id: 'parent-1',
      title: 'Parent request',
      author: const Profile(id: 'auth', displayName: 'Author'),
      createdAt: now,
      updatedAt: now,
      status: terminal ? BeaconStatus.closed : BeaconStatus.open,
    ),
    myProfile: const Profile(id: 'auth', displayName: 'Author'),
    offersRead: BeaconContextSlice.loadedEmpty,
    membershipRead: BeaconContextSlice.loadedEmpty,
    roomParticipantsLoaded: true,
  );
}

class _FakeBeaconViewCubit extends Cubit<BeaconViewState>
    implements BeaconViewCubit {
  _FakeBeaconViewCubit(BeaconViewState initial) : super(initial);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrap({
  required Widget child,
  required BeaconHierarchyCubit hierarchyCubit,
  BeaconViewCubit? beaconViewCubit,
}) {
  return MaterialApp(
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('en'),
    home: Scaffold(
      body: MultiBlocProvider(
        providers: [
          BlocProvider<BeaconHierarchyCubit>.value(value: hierarchyCubit),
          if (beaconViewCubit != null)
            BlocProvider<BeaconViewCubit>.value(value: beaconViewCubit),
        ],
        child: child,
      ),
    ),
  );
}

void main() {
  testWidgets(
    'a failed child group shows a danger shared notice and Retry reloads only that group',
    (tester) async {
      await usePhoneSurface(tester);
      final sent = <WireSent>[];
      var failedOnce = false;
      await withRemoteWire(
        const {
          'BeaconHierarchyCapabilities': {
            '__typename': 'query_root',
            'beaconHierarchyCapabilities': {
              '__typename': 'v2_BeaconHierarchyCapabilities',
              'canListChildren': true,
              'canCreateChild': true,
              'denialCode': null,
            },
          },
          'BeaconChildren': {
            '__typename': 'query_root',
            'beaconChildren': {
              '__typename': 'v2_BeaconHierarchyPage',
              'nextCursor': null,
              'summaries': <Object>[],
            },
          },
        },
        sent,
        errorFor: (request) {
          if (request.operationName != 'BeaconChildren' ||
              request.variables['group'] != 'active' ||
              failedOnce) {
            return null;
          }
          failedOnce = true;
          return {'message': 'The child list could not be loaded'};
        },
        (remote) async {
          final cubit = BeaconHierarchyCubit(
            beaconId: 'parent-1',
            hierarchyCase: _hierarchyCase(BeaconHierarchyRepository(remote)),
          );
          addTearDown(cubit.close);
          await tester.runAsync(cubit.load);
          await tester.pumpWidget(
            _wrap(
              hierarchyCubit: cubit,
              child: BeaconChildRequestsSection(beaconState: _beaconState()),
            ),
          );
          await tester.pumpAndSettle();

          final l10n = lookupL10n(const Locale('en'));
          final message = find.text(l10n.beaconViewLoadErrorBody);
          final retry = find.text(l10n.myWorkRetry);
          expect(message, findsOneWidget);
          expectNoticeMessageSemantics(l10n.beaconViewLoadErrorBody);
          expectNoticeActionSemantics(tester, retry);
          final start = sent.length;
          await tester.runAsync(() async {
            final recovered = cubit.stream.firstWhere(
              (s) => !s.active.loading && s.active.error == null,
            );
            await tester.tap(retry);
            await recovered.timeout(const Duration(seconds: 5));
          });
          expect(
            sent
                .skip(start)
                .map((r) => (r.operationName, r.variables['group'])),
            [('BeaconChildren', 'active')],
          );
          // Inspect the failure frame before pumping the successful retry state.
          final notice = expectWrappedNotice(
            tester,
            message: message,
            wrapper: null,
            tone: TenturaTone.danger,
          );
          expect(find.descendant(of: notice, matching: retry), findsOneWidget);
          await tester.pumpAndSettle();
          expect(message, findsNothing);
        },
      );
    },
  );

  testWidgets('empty eligible parent shows empty copy and create action', (
    tester,
  ) async {
    final cubit = BeaconHierarchyCubit(
      beaconId: 'parent-1',
      hierarchyCase: _hierarchyCase(FakeBeaconHierarchyRepositoryPort()),
    );
    addTearDown(cubit.close);

    await tester.pumpWidget(
      _wrap(
        hierarchyCubit: cubit,
        child: BeaconChildRequestsSection(beaconState: _beaconState()),
      ),
    );
    await cubit.load();
    await tester.pumpAndSettle();

    final l10n = await L10n.delegate.load(const Locale('en'));
    expect(
      find.text(
        '${l10n.beaconChildRequestsTitle} · ${l10n.requestChildRequestsNone}',
      ),
      findsOneWidget,
    );
    expect(find.text(l10n.requestChildRequestsCreate), findsOneWidget);
    expect(find.text(l10n.beaconChildRequestsDeletedTitle), findsNothing);
  });

  testWidgets(
    'child cards retain the title, 40px tile, status and description',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final cubit = BeaconHierarchyCubit(
        beaconId: 'parent-1',
        hierarchyCase: _hierarchyCase(
          FakeBeaconHierarchyRepositoryPort(
            capabilities: const BeaconHierarchyCapabilities(
              canListChildren: true,
              canCreateChild: false,
            ),
            childrenByGroup: {
              BeaconHierarchyChildGroup.active: BeaconHierarchyPage(
                summaries: [
                  BeaconHierarchySummary(
                    beaconId: 'child-ladder',
                    isTombstone: false,
                    title: 'Find a ladder',
                    description: 'Ask the neighbours first.',
                    status: BeaconStatus.open,
                    publishedAt: DateTime.utc(2026),
                  ),
                ],
              ),
            },
          ),
        ),
      );
      addTearDown(cubit.close);
      await tester.pumpWidget(
        _wrap(
          hierarchyCubit: cubit,
          child: BeaconChildRequestsSection(beaconState: _beaconState()),
        ),
      );
      await cubit.load();
      await tester.pumpAndSettle();

      final card = find.byType(BeaconChildRequestCard);
      expect(card, findsOneWidget);
      final title = find.descendant(
        of: card,
        matching: find.text('Find a ladder'),
      );
      final status = find.descendant(
        of: card,
        matching: find.text('Open', findRichText: true),
      );
      final glyph = find.descendant(
        of: card,
        matching: find.byType(BeaconIdentityNeutralGlyph),
      );
      expect(title, findsOneWidget);
      expect(status, findsOneWidget);
      expect(glyph, findsOneWidget);
      final theme = Theme.of(tester.element(title));
      expect(
        tester.widget<Text>(title).style,
        theme.textTheme.titleSmall!.copyWith(
          color: theme.colorScheme.onSurface,
        ),
      );
      expect(tester.getSize(glyph), const Size.square(40));
      expect(
        tester.getTopLeft(status).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(title).dy),
      );
      expect(
        find.descendant(
          of: card,
          matching: find.text('Ask the neighbours first.'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('terminal parent hides create action but lists children', (
    tester,
  ) async {
    final cubit = BeaconHierarchyCubit(
      beaconId: 'parent-1',
      hierarchyCase: _hierarchyCase(
        FakeBeaconHierarchyRepositoryPort(
          capabilities: const BeaconHierarchyCapabilities(
            canListChildren: true,
            canCreateChild: false,
          ),
          childrenByGroup: {
            BeaconHierarchyChildGroup.active: BeaconHierarchyPage(
              summaries: [_summary(title: 'Still readable')],
            ),
          },
        ),
      ),
    );
    addTearDown(cubit.close);

    await tester.pumpWidget(
      _wrap(
        hierarchyCubit: cubit,
        child: BeaconChildRequestsSection(
          beaconState: _beaconState(terminal: true),
        ),
      ),
    );
    await cubit.load();
    await tester.pumpAndSettle();

    final l10n = await L10n.delegate.load(const Locale('en'));
    expect(find.text(l10n.beaconCreateChildRequest), findsNothing);
    expect(find.text('Still readable'), findsOneWidget);
    expect(find.text(l10n.beaconChildRequestsDeletedTitle), findsNothing);
  });

  testWidgets('deleted fold is shown only when tombstones exist', (
    tester,
  ) async {
    final cubit = BeaconHierarchyCubit(
      beaconId: 'parent-1',
      hierarchyCase: _hierarchyCase(
        FakeBeaconHierarchyRepositoryPort(
          childrenByGroup: {
            BeaconHierarchyChildGroup.deleted: BeaconHierarchyPage(
              summaries: [_summary(id: 'gone', tombstone: true)],
            ),
          },
        ),
      ),
    );
    addTearDown(cubit.close);

    await tester.pumpWidget(
      _wrap(
        hierarchyCubit: cubit,
        child: BeaconChildRequestsSection(beaconState: _beaconState()),
      ),
    );
    await cubit.load();
    await tester.pumpAndSettle();

    final l10n = await L10n.delegate.load(const Locale('en'));
    expect(find.text(l10n.beaconChildRequestsDeletedTitle), findsOneWidget);
    expect(find.text(l10n.beaconDeletedChild), findsNothing);
  });

  testWidgets('deleted tombstone card is not tappable', (tester) async {
    final l10n = await L10n.delegate.load(const Locale('en'));
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: BeaconChildRequestCard(
            summary: _summary(id: 'gone', tombstone: true),
            currentUserId: 'viewer',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.beaconDeletedChild), findsOneWidget);
    expect(
      tester
          .widget<BeaconChildRequestCard>(
            find.byType(BeaconChildRequestCard),
          )
          .summary
          .isTombstone,
      isTrue,
    );
  });

  testWidgets('parent link states render expected copy', (tester) async {
    final l10n = await L10n.delegate.load(const Locale('en'));

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: const Scaffold(
          body: Column(
            children: [
              BeaconHierarchyParentLink(
                reference: BeaconParentReference.none,
              ),
              BeaconHierarchyParentLink(
                reference: BeaconParentReference.unavailable,
              ),
              BeaconHierarchyParentLink(
                reference: BeaconParentReference(
                  state: BeaconParentReferenceState.available,
                  beaconId: 'parent-1',
                  title: 'Parent title',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.beaconParentUnavailable), findsOneWidget);
    expect(find.text('Parent title'), findsOneWidget);
  });

  testWidgets('evicting hierarchy access hides child section mid-session', (
    tester,
  ) async {
    final cubit = BeaconHierarchyCubit(
      beaconId: 'parent-1',
      hierarchyCase: _hierarchyCase(
        FakeBeaconHierarchyRepositoryPort(
          childrenByGroup: {
            BeaconHierarchyChildGroup.active: BeaconHierarchyPage(
              summaries: [_summary(title: 'Visible child')],
            ),
          },
        ),
      ),
    );
    addTearDown(cubit.close);

    final beaconViewCubit = _FakeBeaconViewCubit(_beaconState());
    addTearDown(beaconViewCubit.close);
    final screenCubit = ScreenCubit.local();
    addTearDown(screenCubit.close);

    await tester.pumpWidget(
      _wrap(
        hierarchyCubit: cubit,
        beaconViewCubit: beaconViewCubit,
        child: BeaconNowSurface(
          beaconViewCubit: beaconViewCubit,
          screenCubit: screenCubit,
          beaconState: beaconViewCubit.state,
          onSurfaceSelected: (_) {},
          onActivatePeopleTabAttention: () {},
          onFocusCoordinationItem: (_) {},
          onOpenGeneralThread: () {},
        ),
      ),
    );
    await cubit.load();
    await tester.pumpAndSettle();

    expect(find.text('Visible child'), findsOneWidget);

    cubit.evictHierarchyAccess();
    await tester.pumpAndSettle();

    expect(find.text('Visible child'), findsNothing);
  });
}
