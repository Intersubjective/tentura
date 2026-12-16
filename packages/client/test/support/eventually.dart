import 'package:flutter_test/flutter_test.dart' show fail;

/// Explicit synchronization for tests on real async: polls [condition] until
/// it holds, instead of sleeping a fixed time and hoping the in-memory work
/// finished. The verdict never depends on how long the wait took; [hangGuard]
/// only stops a test that would otherwise hang.
///
/// For "exactly N" checks, wait until the count reaches N, then assert it
/// equals N.
Future<void> eventually(
  bool Function() condition, {
  String reason = 'the expected state was never reached',
  Duration hangGuard = const Duration(seconds: 30),
}) async {
  final waited = Stopwatch()..start();
  while (!condition()) {
    if (waited.elapsed > hangGuard) fail(reason);
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}
