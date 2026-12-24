import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';

import 'post_draft_server_autosave_wire_test.dart' show withServerPostComposer;

void main() {
  testWidgets('a Post at the grapheme limit plus a space saves and publishes', (
    tester,
  ) async {
    await withServerPostComposer(tester, (cubit, forward, wire) async {
      // 2,048 graphemes after trimming, but more than 2,048 UTF-16 code units.
      final body = '${'а' * 2045}e\u0301👨‍👩‍👧‍👦🇺🇦 ';
      await tester.enterText(find.byKey(PostCreateScreen.textFieldKey), body);
      await tester.pump();

      await cubit.flushPostDraft().timeout(const Duration(seconds: 3));
      final writes = wire.calls('PostUpdateDraft');
      expect(
        writes,
        hasLength(1),
        reason: 'Trailing space must not block saving',
      );
      expect(writes.single.variables['body'], body);
      expect(wire.body, body);
      expect(find.text('2048/2048'), findsOneWidget);

      final published = await cubit.publishPost(
        body: body,
        mentions: const [],
        forwardCubit: forward,
        forwardPolicy: cubit.state.postForwardPolicy,
        attachments: const [],
      );
      expect(published, isTrue);
      expect(wire.calls('PostPublish').single.variables['body'], body);
    });
  });
}
