@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../../support/sentry_trace_capture.dart';
import 'agent_budget_pg_fixture.dart';

Future<void> main() => AgentBudgetPgFixture.register('alert', (fixture) {
  test(
    'alerts once for 21 forwards inside five minutes and sends only identifiers and counts',
    () async {
      final harness = fixture();
      final first = await harness.issue();
      final second = await harness.issue();
      final capture = SentryEventCapture();
      addTearDown(capture.stop);
      await capture.start();

      expectPerformed(await harness.share(first, 20), 20);
      expect(
        capture.events,
        isEmpty,
        reason: 'Exactly 20 recipients is below the alert threshold',
      );
      expectPerformed(await harness.share(second, 11), 11);
      expect(
        capture.events,
        isEmpty,
        reason: 'Recipients from different grants must not be pooled',
      );

      harness.now = harness.now.add(const Duration(minutes: 6));
      expectPerformed(await harness.share(second, 10, offset: 11), 10);
      expect(
        capture.events,
        isEmpty,
        reason: 'Recipients six minutes apart must not accumulate',
      );

      const name = 'Morgan Forward Privacy Fixture';
      const email = 'forward-privacy-fixture@example.test';
      const note = 'Confidential forward note from the privacy fixture';
      const privateArguments = {
        'recipient_name': name,
        'recipient_email': email,
        'note': note,
      };
      expectPerformed(
        await harness.share(first, 11, offset: 20, extra: privateArguments),
        11,
      );
      expect(capture.events, isEmpty, reason: 'The earlier window has expired');

      harness.now = harness.now.add(const Duration(minutes: 4));
      expectPerformed(
        await harness.share(first, 10, offset: 31, extra: privateArguments),
        10,
      );
      expect(capture.events, hasLength(1));

      final json = capture.events.single.toJson();
      final metadata = [
        json['tags'],
        json['extra'],
      ].whereType<Map<String, Object?>>().expand((fields) => fields.values);
      expect(metadata, contains(first.id));
      expect(metadata, contains(anyOf(21, '21')));
      final event = jsonEncode(json);
      for (final sensitive in [name, email, note]) {
        expect(event, isNot(contains(sensitive)));
      }
    },
  );
});
