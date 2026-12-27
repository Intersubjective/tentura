// «Return to inbox» in the list of removed items: the real screen, cubit,
// InboxCase and InboxRepository over the link chain, with only HTTP faked.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_cubit.dart';
import 'package:tentura/features/inbox/ui/screen/inbox_rejected_screen.dart';
import 'package:tentura/features/inbox/ui/widget/inbox_watchlist_row.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/forward_removal_contract.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'forward_removal_wire_support.dart';

class _Router extends Mock implements StackRouter {
  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => false;
}

class _ViewerProfile extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: removalWireViewer, displayName: 'Viewer'),
  );

  @override
  Stream<ProfileState> get stream => const Stream.empty();

  @override
  bool get isClosed => false;

  @override
  Future<void> close() async {}
}

/// Opens the list of removed items as [server] has it and runs [body] on it.
Future<void> _withRemovedList(
  WidgetTester tester,
  RemovalServer server,
  Future<void> Function(InboxCubit cubit) body,
) => tester.runAsync(
  () => server.run((remote) async {
    final cubit = InboxCubit(
      userId: removalWireViewer,
      inboxCase: RemovalClient(remote).inbox,
      effects: FakeUiEffectPort(),
    );
    final router = _Router();
    await tester.pumpWidget(
      RouterScope(
        controller: router,
        stateHash: 0,
        inheritableObserversBuilder: () => const [],
        child: StackRouterScope(
          controller: router,
          stateHash: 0,
          child: MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<InboxCubit>.value(value: cubit),
                  BlocProvider<ProfileCubit>.value(value: _ViewerProfile()),
                  BlocProvider(create: (_) => ScreenCubit.local()),
                ],
                child: const InboxRejectedScreen(),
              ),
            ),
          ),
        ),
      ),
    );
    await _settle(tester);
    expect(find.byType(InboxWatchlistRow), findsOneWidget);
    await body(cubit);
    await tester.pumpWidget(const SizedBox());
    await cubit.close();
  }),
);

/// Lets the requests in flight finish and shows what they brought.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump();
  }
}

Future<void> _returnToInbox(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.more_vert));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(find.text('Move to Activity'));
  await _settle(tester);
}

void main() {
  testWidgets('returning an item withdraws its removal and empties the list', (
    tester,
  ) async {
    final server = RemovalServer();
    await _withRemovedList(tester, server, (cubit) async {
      await _returnToInbox(tester);

      expect(
        server.asked.map(
          (r) => (r.operation, r.arguments[RemovalWire.returnToInbox.argument]),
        ),
        [(RemovalWire.returnToInbox.operation, removedRequest)],
      );
      expect(
        server.sent.map((r) => r.operationName),
        isNot(contains('InboxSetStatus')),
        reason: 'a bare status write would leave the contact marks behind',
      );
      expect(find.byType(InboxWatchlistRow), findsNothing);
      expect(cubit.state.needsMe.single.beaconId, removedRequest);
    });
  });

  testWidgets('a newer decision from another session is shown, not replaced', (
    tester,
  ) async {
    final server = RemovalServer();
    await _withRemovedList(tester, server, (cubit) async {
      // Another session follows the Request while this list is open.
      server
        ..inboxStatus = 1
        ..applied = false;
      await _returnToInbox(tester);

      expect(server.inboxStatus, 1);
      expect(cubit.state.items.single.status, InboxItemStatus.watching);
      expect(find.byType(InboxWatchlistRow), findsNothing);
    });
  });

  testWidgets('an item the server keeps removed stays in the list', (
    tester,
  ) async {
    final server = RemovalServer()..applied = false;
    await _withRemovedList(tester, server, (cubit) async {
      await _returnToInbox(tester);

      expect(server.inboxStatus, 2);
      expect(cubit.state.items.single.status, InboxItemStatus.rejected);
      expect(find.byType(InboxWatchlistRow), findsOneWidget);
    });
  });
}
