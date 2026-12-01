@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:tentura/data/repository/platform_repository.dart';

import '../support/app_update_banner_harness.dart';

void main() {
  const installed = String.fromEnvironment('FLUTTER_BUILD_NAME');
  final nextRelease = Version.parse(installed).nextMinor.toString();

  group('Web update checks after deployment', () {
    test('the running version comes from the compiled build', () async {
      final version = await http.runWithClient(
        () => PlatformRepository(log: Logger.root).getAppVersion(),
        () => MockClient(
          (_) async => http.Response('{"version":"$nextRelease"}', 200),
        ),
      );
      expect(version, installed);
    });

    testWidgets('a refused sign-in still prompts the older tab to refresh', (
      tester,
    ) async {
      final count = await http.runWithClient(
        () => updateBannerCount(tester, floor: nextRelease, rejectSignIn: true),
        () => MockClient(
          (_) async => http.Response('{"version":"$nextRelease"}', 200),
        ),
      );
      expect(count, 1);
      expect(tester.takeException(), isNull);
    }, timeout: const Timeout(Duration(seconds: 30)));

    testWidgets('a newer deployment prompts a tab that still meets the floor', (
      tester,
    ) async {
      final count = await http.runWithClient(
        () => updateBannerCount(tester, floor: installed),
        () => MockClient(
          (_) async => http.Response('{"version":"$nextRelease"}', 200),
        ),
      );
      expect(count, 1);
      expect(tester.takeException(), isNull);
    }, timeout: const Timeout(Duration(seconds: 30)));

    testWidgets('a tab on the deployed version has no refresh prompt', (
      tester,
    ) async {
      final count = await http.runWithClient(
        () => updateBannerCount(tester, floor: installed),
        () => MockClient(
          (_) async => http.Response('{"version":"$installed"}', 200),
        ),
      );
      expect(count, 0);
      expect(tester.takeException(), isNull);
    }, timeout: const Timeout(Duration(seconds: 30)));

    testWidgets(
      'a reconnect detects a deployment when the floor is unchanged',
      (
        tester,
      ) async {
        var deployed = installed;
        final count = await http.runWithClient(
          () => updateBannerCount(
            tester,
            floor: installed,
            beforeReconnect: () => deployed = nextRelease,
          ),
          () => MockClient(
            (_) async => http.Response('{"version":"$deployed"}', 200),
          ),
        );
        expect(count, 1);
        expect(tester.takeException(), isNull);
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    final manifestFailures = <String, Future<http.Response> Function()>{
      'an HTTP error': () async => http.Response('', 503),
      'a network error': () async => throw http.ClientException('Offline'),
      'malformed JSON': () async => http.Response('{', 200),
    };
    for (final entry in manifestFailures.entries) {
      for (final meetsFloor in [true, false]) {
        testWidgets(
          'after ${entry.key}, a tab ${meetsFloor ? 'at the floor stays open without a prompt' : 'below the floor still gets a refresh prompt'}',
          (tester) async {
            final requests = <Uri>[];
            final count = await http.runWithClient(
              () => updateBannerCount(
                tester,
                floor: meetsFloor ? installed : nextRelease,
              ),
              () => MockClient((request) {
                requests.add(request.url);
                return entry.value();
              }),
            );
            expect(
              count,
              meetsFloor ? 0 : 1,
              reason: 'Installed $installed. Manifest requests: $requests.',
            );
            expect(tester.takeException(), isNull);
            if (meetsFloor) {
              expect(
                requests.map((uri) => uri.pathSegments.last),
                contains('version.json'),
              );
            }
          },
          timeout: const Timeout(Duration(seconds: 30)),
        );
      }
    }
  });

  for (final (label, latest, floor, banners, manifestReads, reconnect) in [
    ('cutover', nextRelease, nextRelease, 1, 0, false),
    ('new deploy with unchanged floor', nextRelease, '7.78.3', 1, 2, true),
    ('current tab', installed, installed, 0, 1, false),
    ('floor ahead of manifest', installed, nextRelease, 1, 0, false),
  ]) {
    testWidgets('update banner after pong for $label', (tester) async {
      var deployed = reconnect ? installed : latest;
      final requests = <Uri>[];
      final count = await http.runWithClient(
        () => updateBannerCount(
          tester,
          floor: floor,
          beforeReconnect: reconnect ? () => deployed = latest : null,
        ),
        () => MockClient((request) async {
          requests.add(request.url);
          return http.Response('{"version":"$deployed"}', 200);
        }),
      );
      expect(
        requests.map((uri) => uri.pathSegments.last),
        everyElement('version.json'),
      );
      expect(
        count,
        banners,
        reason:
            'Installed $installed, deployed $deployed, floor $floor, requests $requests.',
      );
      expect(requests, hasLength(manifestReads));
      expect(tester.takeException(), isNull);
    }, timeout: const Timeout(Duration(seconds: 30)));
  }

  testWidgets(
    'an outdated web client shows the Russian update notice and refresh action',
    (tester) async {
      expect(
        await updateBannerCount(
          tester,
          installedVersion: '7.75.0',
          floor: '7.76.0',
        ),
        1,
      );
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
