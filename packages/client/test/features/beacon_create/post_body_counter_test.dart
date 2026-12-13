import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';

import 'post_draft_server_autosave_wire_test.dart' show withServerPostComposer;

void main() {
  testWidgets('a Post at the grapheme limit is counted and saved intact', (
    tester,
  ) async {
    await withServerPostComposer(tester, (cubit, _, wire) async {
      // 2,048 graphemes, but more than 2,048 UTF-16 code units.
      final body = '${'а' * 2045}e\u0301👨‍👩‍👧‍👦🇺🇦';
      await tester.enterText(find.byKey(PostCreateScreen.textFieldKey), body);
      await tester.pump();
      expect(find.text('2048/2048'), findsOneWidget);

      await cubit.flushPostDraft().timeout(const Duration(seconds: 3));
      final write = wire.calls('PostUpdateDraft').single;
      expect(write.variables['body'], body);
      expect(wire.body, body);
    });
  });
}
