import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';
import 'package:tentura/features/post_view/ui/widget/post_action.dart';
import 'package:tentura/features/post_view/ui/widget/post_info_sheet.dart';

import 'post_screen_harness.dart';

Finder inPostDetails(Finder matching) => find.descendant(
  of: find.byType(PostInfoSheet),
  matching: matching,
);

Future<({Future<PostAction?> result})> showFixturePostDetails(
  WidgetTester tester, {
  Beacon? beacon,
  Profile viewer = postFixtureAuthor,
  int? viewerRole,
  PostSummary? summary,
  List<RoomMessage>? messages,
  List<BeaconParticipant>? participants,
  Size surface = const Size(390, 844),
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  double textScale = 1,
  DateTime Function()? clock,
}) async {
  // Each invocation is a fresh Post session, including its room lease.
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
  final screen = await pumpPostScreen(
    tester,
    beacon: beacon ?? fixturePost(viewerCanForward: true),
    viewer: viewer,
    viewerRole: viewerRole,
    summary: summary,
    messages: messages,
    participants: participants,
    surface: surface,
    locale: locale,
    brightness: brightness,
    textScale: textScale,
    clock: clock,
    roomExpired: beacon?.isPostArchivedAt((clock ?? DateTime.now)()) ?? false,
  );
  final context = tester.element(find.byType(PostViewScreen));
  final result = showPostInfoSheet(
    context,
    cubit: screen.cubit,
    host: context.read<ThreadHostCubit>(),
  );
  await tester.pumpAndSettle();
  expect(find.byType(PostInfoSheet), findsOneWidget);
  return (
    result: result,
  );
}

Future<void> tapPostDetail(WidgetTester tester, Finder finder) async {
  final target = inPostDetails(finder);
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> expectPostDetailResult(
  WidgetTester tester,
  Future<PostAction?> result,
  PostAction? expected,
) async {
  expect(find.byType(PostInfoSheet), findsNothing);
  await expectLater(
    result.timeout(const Duration(seconds: 1)),
    completion(expected),
  );
}
