import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

/// The text a person sees at first, on opening Details, and on pasting what
/// Copy put on the platform clipboard, whether Details was open or not.
Future<void> expectPrivateLoadErrorDiagnostics(
  WidgetTester tester, {
  required L10n l10n,
  required String title,
  required String message,
  required String exceptionText,
  String? operationLabel,
}) async {
  final panel = find.byType(ScreenLoadErrorPanel);
  expect(panel, findsOneWidget);
  expect(find.text(title), findsOneWidget);
  expect(find.text(message), findsOneWidget);
  final ref = tester.widget<ScreenLoadErrorPanel>(panel).details.supportRef;
  expect(ref.trim(), isNotEmpty);
  final supportLine = l10n.screenLoadErrorSupportRef(ref);
  expect(find.text(supportLine), findsOneWidget);

  final privateFragments = [
    // The bare EN retry-later exception already stringifies to friendly copy.
    if (exceptionText != message) exceptionText,
    ?operationLabel,
  ];
  for (final fragment in privateFragments) {
    expect(find.textContaining(fragment, findRichText: true), findsNothing);
  }

  final copies = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final data = call.arguments as Map<Object?, Object?>;
        copies.add(data['text']! as String);
      }
      return null;
    });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  final copy = find.text(l10n.copyToClipboard);
  expect(copy, findsOneWidget);
  await tester.tap(copy);
  await tester.pump();
  expect(copies, hasLength(1));

  if (privateFragments.isNotEmpty) {
    await tester.tap(find.text(l10n.beaconDetailsSection));
    await tester.pumpAndSettle();
    for (final fragment in privateFragments) {
      expect(find.textContaining(fragment, findRichText: true), findsWidgets);
    }
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    await tester.pump();
    expect(copies, hasLength(2));
  }

  for (final payload in copies) {
    for (final text in [
      title,
      message,
      exceptionText,
      ?operationLabel,
      supportLine,
    ]) {
      expect(payload, contains(text));
    }
  }
  expect(tester.takeException(), isNull);
}
