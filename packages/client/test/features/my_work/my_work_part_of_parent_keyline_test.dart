// The "Part of <parent>" line on a child Request card starts on the same
// keyline as the card's title text, not at the avatar-slot offset.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/mock/client_repository_mocks.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/offer_accepted_dismissals.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_room_card_hints.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import 'my_work_test_support.dart';

const _viewerId = 'author-keyline';
const _parentId = 'b-parent';
const _childId = 'b-child';
const _parentTitle = 'Need a hand moving a couch';
// Left padding of the card body (measured: title x 84 = 16 + 56 + 12).
const _cardContentInset = 16.0;
const _childTitle = 'Child: borrow moving straps';

final class _Profile extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: _viewerId, displayName: 'Me'),
  );

  @override
  Stream<ProfileState> get stream =>
      Stream<ProfileState>.value(state).asBroadcastStream();
}

final class _NoDismissals implements OfferAcceptedDismissalPort {
  @override
  Future<Set<String>> load({required String viewerId}) async => {};

  @override
  Future<Set<String>> dismiss({
    required String viewerId,
    required String beaconId,
  }) async => {};
}

Beacon _beacon(String id, String title, DateTime at) => Beacon.empty.copyWith(
  id: id,
  title: title,
  status: BeaconStatus.open,
  updatedAt: at,
  author: const Profile(id: _viewerId, displayName: 'Me'),
);

void main() {
  setUp(() {
    if (!GetIt.I.isRegistered<Logger>()) {
      GetIt.I.registerSingleton<Logger>(Logger('keyline'));
    }
    GetIt.I
      ..registerSingleton<BeaconRepository>(FakeBeaconRepository())
      ..registerSingleton<ClosureRepository>(ClosureRepositoryMock())
      ..registerSingleton<OfferAcceptedDismissals>(
        OfferAcceptedDismissals(_NoDismissals()),
      );
  });
  tearDown(() async {
    await GetIt.I.unregister<BeaconRepository>();
    await GetIt.I.unregister<ClosureRepository>();
    await GetIt.I.unregister<OfferAcceptedDismissals>();
  });


  testWidgets('Part-of line starts at the same x as the child title', (
    tester,
  ) async {
    registerFakeAppNavigator();
    final repo = FakeMyWorkRepository()
      ..initResult = (
        authoredNonArchived: [
          _beacon(_parentId, _parentTitle, DateTime(2026, 10)),
          _beacon(_childId, _childTitle, DateTime(2026, 10, 2)),
        ],
        helpOfferedNonArchived: const [],
        obligationBeacons: const [],
        archivedCountHint: 0,
      );
    final hints = FakeRoomHints()
      ..hintsByBeaconId = {
        _parentId: const InboxRoomCardHints(
          isRoomMember: true,
          roomUnreadCount: 0,
        ),
        _childId: const InboxRoomCardHints(
          isRoomMember: true,
          roomUnreadCount: 0,
          parentBeaconId: _parentId,
          parentTitle: _parentTitle,
        ),
      };
    final cubit = MyWorkCubit(
      userId: _viewerId,
      myWorkCase: buildTestMyWorkCase(repo: repo, roomHints: hints),
    );
    addTearDown(cubit.close);
    await cubit.stream.firstWhere((s) => s.isSuccess);
    await usePhoneSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<MyWorkCubit>.value(value: cubit),
              BlocProvider<ProfileCubit>.value(value: _Profile()),
              BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
            ],
            child: Scaffold(
              body: BlocBuilder<MyWorkCubit, MyWorkState>(
                builder: (context, state) => ListView(
                  children: [
                    for (final vm in state.nonArchivedCards)
                      MyWorkCardRouter(key: ValueKey(vm.beaconId), vm: vm),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey(_childId));
    final title = find.descendant(of: card, matching: find.text(_childTitle));
    final partOf = find.descendant(
      of: card,
      matching: find.textContaining(L10nEn().myWorkPartOfParent(_parentTitle)),
    );
    expect(title, findsOneWidget);
    expect(partOf, findsOneWidget);
    final tt = tester.element(title).tt;
    final cardLeft = tester.getTopLeft(card).dx;
    // The title keyline is the status-as-eyebrow identity's: media slot plus
    // gap from the card content's left edge. Pinned so the line cannot be
    // aligned by moving the title.
    expect(
      tester.getTopLeft(title).dx - cardLeft,
      closeTo(
        tt.compactMediaSlotSize + tt.avatarTextGap + _cardContentInset,
        .5,
      ),
      reason: 'Title sits at compactMediaSlotSize + avatarTextGap',
    );
    expect(
      tester.getTopLeft(partOf).dx,
      closeTo(tester.getTopLeft(title).dx, .5),
      reason: 'Part-of line sits on the title keyline',
    );
  });
}
