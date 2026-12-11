import 'dart:convert';
import 'dart:io';

import 'multiclient_webdriver_support.dart';

// A v2 draft create must be readable through Hasura before the author can
// select a recipient. Run via run_realtime_multiclient_web_local.sh.
Future<void> main() async {
  final token = Platform.environment['QA_AUTH_TOKEN'];
  final runId = Platform.environment['REALTIME_MULTICLIENT_RUN_ID'];
  final artifactPath =
      Platform.environment['REALTIME_MULTICLIENT_ARTIFACT_DIR'];
  if (token == null || runId == null || artifactPath == null) {
    throw StateError('Run via run_realtime_multiclient_web_local.sh');
  }
  final artifactDir = Directory(artifactPath)..createSync(recursive: true);
  final fixture = await bootstrapFixture(token, runId);
  final author = await BrowserSession.start('author', artifactDir);
  try {
    await author.login(fixture.authorEmail);
    await author.open('/beacon/new');
    final title = 'Draft recipients $runId';
    await author.setTestId('request.title', title);
    await author.setTestId('request.description', 'Recipient proof for $title');
    final stopwatch = Stopwatch()..start();
    await author.clickText('Next: Recipients');
    await waitUntil(() async {
      if (await author.hasText("Couldn't prepare the draft")) {
        throw StateError('Recipients opened without a readable saved draft');
      }
      return author.hasTestId(
        'forward.recipient.checkbox.${fixture.helperUserId}',
      );
    });
    await author.clickTestId(
      'forward.recipient.checkbox.${fixture.helperUserId}',
    );
    File('${artifactDir.path}/timings.json').writeAsStringSync(
      jsonEncode({'select_recipient_ms': stopwatch.elapsedMilliseconds}),
    );
    stdout.writeln(
      'PASS: saved Request draft and selected the fixture recipient',
    );
  } catch (_) {
    await author.captureFailure();
    rethrow;
  } finally {
    await author.finish();
  }
}
