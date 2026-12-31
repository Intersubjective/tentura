@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/bloc/app_update_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/app_update_banner_harness.dart';

const _installedVersion = '7.64.7';
const _previousRelease = '7.92.0';
const _currentRelease = '7.93.0';
const _olderReleases = [
  '7.77.0',
  '7.77.9',
  '7.81.0',
  '7.82.2',
  '7.87.1',
  '7.87.2',
  '7.91.3',
  _previousRelease,
];

void main() {
  testWidgets(
    'upgrade_required shows the update notice even without a pong',
    (tester) async {
      expect(
        await updateBannerCount(
          tester,
          floor: _currentRelease,
          rejectSignIn: true,
        ),
        1,
      );
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'Russian web update notice and refresh action resolve from ARB',
    () async {
      final russianArb =
          jsonDecode(File('l10n/app_ru.arb').readAsStringSync())
              as Map<String, dynamic>;
      const expected = {
        'appUpdateBannerWeb': 'Доступна новая версия. Обновите страницу.',
        'appUpdateBannerRefresh': 'Обновить',
      };
      for (final entry in expected.entries) {
        expect(russianArb, containsPair(entry.key, entry.value));
      }

      final russian = await L10n.delegate.load(const Locale('ru'));
      expect({
        'appUpdateBannerWeb': russian.appUpdateBannerWeb,
        'appUpdateBannerRefresh': russian.appUpdateBannerRefresh,
      }, expected);
    },
  );

  group('the default server floor', () {
    test('requires an update only from the previous client release', () {
      final floor = _defaultServerFloor();
      expect(
        (
          previousNeedsUpdate: compareSemver(_previousRelease, floor) < 0,
          newNeedsUpdate: compareSemver(_currentRelease, floor) < 0,
        ),
        (previousNeedsUpdate: true, newNeedsUpdate: false),
        reason: 'The server announces min_client_version $floor.',
      );
    });

    testWidgets(
      'shows one update banner only on the older client after successive pongs',
      (tester) async {
        final floor = _defaultServerFloor();
        final current = await updateBannerCount(
          tester,
          installedVersion: _currentRelease,
          floor: floor,
          repeatPong: true,
        );
        final previous = await updateBannerCount(
          tester,
          installedVersion: _previousRelease,
          floor: floor,
          repeatPong: true,
        );
        expect(
          (previous: previous, current: current),
          (previous: 1, current: 0),
          reason: 'Update banners after receiving min_client_version $floor.',
        );
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  });

  testWidgets(
    'an installed client below the announced floor sees the update banner',
    (tester) async {
      final floor = _defaultServerFloor();
      expect(
        await updateBannerCount(
          tester,
          installedVersion: _installedVersion,
          floor: floor,
        ),
        1,
        reason: 'Client $_installedVersion received min_client_version $floor.',
      );
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'the default floor shows an update banner on older releases '
    'and none on the supported release',
    (tester) async {
      final floor = _defaultServerFloor();
      expect(
        {
          for (final version in [..._olderReleases, _currentRelease])
            version: await updateBannerCount(
              tester,
              installedVersion: version,
              floor: floor,
            ),
        },
        {for (final version in _olderReleases) version: 1, _currentRelease: 0},
        reason: 'Update banners after receiving min_client_version $floor.',
      );
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'successive pongs leave one update banner for the previous release',
    (tester) async {
      final floor = _defaultServerFloor();
      expect(
        await updateBannerCount(
          tester,
          installedVersion: _previousRelease,
          floor: floor,
          repeatPong: true,
        ),
        1,
        reason: 'Client $_previousRelease received min_client_version $floor.',
      );
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}

String _defaultServerFloor() {
  // The server's PostgreSQL-backed websocket test verifies that the deployed
  // default is sent in this frame. Use that default as wire input here.
  final serverEnv = File('../server/lib/env.dart').readAsStringSync();
  return RegExp(
    "const kDefaultMinClientVersion = '([^']+)';",
  ).firstMatch(serverEnv)!.group(1)!;
}
