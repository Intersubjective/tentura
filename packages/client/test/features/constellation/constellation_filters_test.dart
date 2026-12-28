import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/constellation_filters.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_filter_bar.dart';

import 'fixtures/constellation_list_surface_fixture.dart';

ConstellationRequestRef _request({
  required String id,
  Set<String> needs = const {},
  String? primaryNeedSlug,
  DateTime? startAt,
  DateTime? endAt,
  DateTime? lastActivityAt,
  String? addressLabel,
  bool hasCoordinates = false,
}) {
  return constellationRequestRef(
    ConstellationRequest(
      id: id,
      authorId: 'author',
      title: id,
      status: 0,
      needs: [...needs],
      primaryNeedSlug: primaryNeedSlug,
      startAt: startAt,
      endAt: endAt,
      lastActivityAt: lastActivityAt,
      addressLabel: addressLabel,
      hasCoordinates: hasCoordinates,
    ),
  );
}

ConstellationFilters _filters({
  LocationFilter location = LocationFilter.any,
  TimingFilter timing = timingFilterAny,
  ActivityRecencyFilter activityRecency = activityRecencyFilterAny,
  bool includeUnspecified = true,
}) {
  return (
    location: location,
    timing: timing,
    activityRecency: activityRecency,
    includeUnspecified: includeUnspecified,
  );
}

void main() {
  group('Field filter notices', () {
    testWidgets('empty results offer a neutral notice that clears the filter', (
      tester,
    ) async {
      await withListSurface(tester, (cubit) async {
        cubit.setFilterTiming(timingFilterWithinDays(7));
        cubit.setFilterIncludeUnspecified(false);
        await tester.pumpAndSettle();
        final notices = tester
            .widgetList<TenturaNotice>(
              noticeForKey('constellation.filter.empty'),
            )
            .toList();
        final clear = find.byKey(const Key('constellation.filter.clear'));
        await tester.ensureVisible(clear);
        await tester.tap(clear);
        await tester.pumpAndSettle();
        expect(cubit.hasActiveFilters, isFalse);
        expect(
          find.byKey(const Key('constellation.filter.empty')),
          findsNothing,
        );
        expect(notices, hasLength(1));
        expect(notices.single.tone, isNot(TenturaTone.attention));
      }, list: false);
    });

    testWidgets(
      'cap notices use non-attention surfaces and offer a way to List view',
      (tester) async {
        await withListSurface(
          tester,
          (cubit) async {
            // Inject just the local renderer saturation flag. The other caps come
            // from the wire response; this test is about the UI, not cap thresholds.
            cubit.emit(cubit.state.copyWith(capped: true));
            await tester.pumpAndSettle();
            // The capped top chrome is scrollable. Look inside its mounted
            // notice region and bring each message into view before inspection.
            final chrome = find.byType(ConstellationFieldNotices);
            expect(chrome, findsOneWidget);
            final notices = <String, List<TenturaTone>>{};
            for (final suffix in [
              'peers_capped',
              'requests_capped',
              'render_budget_capped',
            ]) {
              final key = 'constellation.notice.$suffix';
              final message = find.descendant(
                of: chrome,
                matching: find.byKey(Key(key)),
              );
              expect(
                message,
                findsOneWidget,
                reason: '$key is mounted in Field chrome',
              );
              await tester.ensureVisible(message);
              await tester.pumpAndSettle();
              notices[key] = tester
                  .widgetList<TenturaNotice>(noticeForKey(key))
                  .map((n) => n.tone)
                  .toList();
            }
            final fallback = find.byKey(
              const Key('constellation.notice.fallback_list'),
            );
            await tester.ensureVisible(fallback);
            await tester.pumpAndSettle();
            expect(fallback.hitTestable(), findsOneWidget);
            await tester.tap(fallback);
            await tester.pumpAndSettle();
            expect(cubit.state.viewMode, ConstellationViewMode.text);
            expect(listPerson(listContactId), findsOneWidget);
            expect(
              notices,
              {
                for (final key in notices.keys)
                  key: allOf(
                    hasLength(1),
                    isNot(contains(TenturaTone.attention)),
                  ),
              },
              reason:
                  'Each keyed cap message must use one non-attention TenturaNotice',
            );
          },
          capped: true,
          list: false,
        );
      },
    );
  });

  group('filterRequestIds', () {
    test('clearing filters returns the original id set exactly', () {
      final requests = [
        _request(id: 'a'),
        _request(id: 'b', needs: {'drill'}),
        _request(id: 'c', endAt: DateTime.utc(2026, 1, 1)),
      ];
      final originalIds = requests.map((r) => r.id).toSet();

      final filtered = filterRequestIds(
        requests: requests,
        filters: _filters(),
        asOfUtc: DateTime.utc(2026, 6, 1),
      );

      expect(filtered, originalIds);
    });

    group('needs', () {
      final now = DateTime.utc(2026, 6, 1);
      final soon = now.add(const Duration(days: 2));
      final idle = now.subtract(const Duration(days: 60));

      for (final (name, filters, expected) in [
        ('no filter', _filters(), {'plain', 'place', 'soon', 'idle'}),
        (
          'only dated Requests',
          _filters(
            timing: timingFilterWithinDays(7),
            includeUnspecified: false,
          ),
          {'soon'},
        ),
        (
          'undated Requests left out without a date filter',
          _filters(includeUnspecified: false),
          {'plain', 'place', 'soon', 'idle'},
        ),
        (
          'a location',
          _filters(location: LocationFilter.hasLocation),
          {'place'},
        ),
        (
          'no date',
          _filters(timing: timingFilterUndated),
          {
            'plain',
            'place',
            'idle',
          },
        ),
        (
          'recent activity',
          _filters(activityRecency: activityRecencyFilterWithinDays(30)),
          {'plain', 'place', 'soon'},
        ),
      ]) {
        test('never change what $name shows', () {
          for (final (needs, primary) in [
            (const <String>{}, null),
            (const {'drill'}, null),
            (const <String>{}, 'drill'),
            (const {'ride', 'drill'}, 'ride'),
          ]) {
            ConstellationRequestRef request(
              String id, {
              String? address,
              DateTime? endAt,
              DateTime? activity,
            }) => _request(
              id: id,
              needs: needs,
              primaryNeedSlug: primary,
              addressLabel: address,
              endAt: endAt,
              lastActivityAt: activity ?? now,
            );
            expect(
              filterRequestIds(
                requests: [
                  request('plain'),
                  request('place', address: 'Main St'),
                  request('soon', endAt: soon),
                  request('idle', activity: idle),
                ],
                filters: filters,
                asOfUtc: now,
              ),
              expected,
              reason: '$needs, first $primary',
            );
          }
        });
      }
    });

    group('location', () {
      test(
        'unspecified selects requests with neither address nor coordinates',
        () {
          final noLocation = _request(id: 'none');
          final withLabel = _request(id: 'label', addressLabel: 'Main St');
          final withCoords = _request(id: 'coords', hasCoordinates: true);
          final blankLabel = _request(id: 'blank', addressLabel: '   ');

          final filtered = filterRequestIds(
            requests: [noLocation, withLabel, withCoords, blankLabel],
            filters: _filters(location: LocationFilter.unspecified),
            asOfUtc: DateTime.utc(2026, 6, 1),
          );

          expect(filtered, {'none', 'blank'});
        },
      );

      test('no request is classified remote', () {
        final remoteLike = _request(id: 'remote', addressLabel: 'Remote');
        final filtered = filterRequestIds(
          requests: [remoteLike],
          filters: _filters(location: LocationFilter.unspecified),
          asOfUtc: DateTime.utc(2026, 6, 1),
        );
        expect(filtered, isEmpty);
      });

      test('hasLocation matches address or coordinates', () {
        final withLabel = _request(id: 'label', addressLabel: 'Park');
        final withCoords = _request(id: 'coords', hasCoordinates: true);
        final neither = _request(id: 'neither');

        final filtered = filterRequestIds(
          requests: [withLabel, withCoords, neither],
          filters: _filters(location: LocationFilter.hasLocation),
          asOfUtc: DateTime.utc(2026, 6, 1),
        );

        expect(filtered, {'label', 'coords'});
      });
    });

    group('timing withinDays', () {
      final asOfUtc = DateTime.utc(2026, 6, 1, 12);
      const days = 7;
      final intervalEnd = asOfUtc.add(const Duration(days: days));
      final timing = timingFilterWithinDays(days);

      test('deadline exactly at asOfUtc is included', () {
        final request = _request(id: 'd', endAt: asOfUtc);
        final filtered = filterRequestIds(
          requests: [request],
          filters: _filters(timing: timing),
          asOfUtc: asOfUtc,
        );
        expect(filtered, {'d'});
      });

      test('deadline exactly at asOfUtc + n days is included', () {
        final request = _request(id: 'd', endAt: intervalEnd);
        final filtered = filterRequestIds(
          requests: [request],
          filters: _filters(timing: timing),
          asOfUtc: asOfUtc,
        );
        expect(filtered, {'d'});
      });

      test('deadline one second past asOfUtc + n days is excluded', () {
        final request = _request(
          id: 'd',
          endAt: intervalEnd.add(const Duration(seconds: 1)),
        );
        final filtered = filterRequestIds(
          requests: [request],
          filters: _filters(timing: timing),
          asOfUtc: asOfUtc,
        );
        expect(filtered, isEmpty);
      });

      test('deadline one second before asOfUtc is excluded', () {
        final request = _request(
          id: 'd',
          endAt: asOfUtc.subtract(const Duration(seconds: 1)),
        );
        final filtered = filterRequestIds(
          requests: [request],
          filters: _filters(timing: timing),
          asOfUtc: asOfUtc,
        );
        expect(filtered, isEmpty);
      });

      test('event overlapping the interval is included', () {
        final request = _request(
          id: 'e',
          startAt: asOfUtc.subtract(const Duration(days: 2)),
          endAt: asOfUtc.add(const Duration(days: 1)),
        );
        final filtered = filterRequestIds(
          requests: [request],
          filters: _filters(timing: timing),
          asOfUtc: asOfUtc,
        );
        expect(filtered, {'e'});
      });

      test('undated request follows includeUnspecified', () {
        final request = _request(id: 'u');

        final included = filterRequestIds(
          requests: [request],
          filters: _filters(timing: timing),
          asOfUtc: asOfUtc,
        );
        expect(included, {'u'});

        final excluded = filterRequestIds(
          requests: [request],
          filters: _filters(timing: timing, includeUnspecified: false),
          asOfUtc: asOfUtc,
        );
        expect(excluded, isEmpty);
      });

      test('different asOfUtc changes the result', () {
        final deadline = asOfUtc.add(const Duration(days: 3));
        final request = _request(id: 'd', endAt: deadline);

        final included = filterRequestIds(
          requests: [request],
          filters: _filters(timing: timing),
          asOfUtc: asOfUtc,
        );
        expect(included, {'d'});

        final excluded = filterRequestIds(
          requests: [request],
          filters: _filters(timing: timing),
          asOfUtc: deadline.add(const Duration(days: 1)),
        );
        expect(excluded, isEmpty);
      });
    });

    group('timing undated', () {
      test('selects only undated requests', () {
        final undated = _request(id: 'u');
        final deadline = _request(id: 'd', endAt: DateTime.utc(2026, 6, 2));
        final event = _request(
          id: 'e',
          startAt: DateTime.utc(2026, 6, 2),
        );

        final filtered = filterRequestIds(
          requests: [undated, deadline, event],
          filters: _filters(timing: timingFilterUndated),
          asOfUtc: DateTime.utc(2026, 6, 1),
        );

        expect(filtered, {'u'});
      });
    });

    test('returns request ids only and takes no person input', () {
      final requests = [_request(id: 'only-id')];
      final filtered = filterRequestIds(
        requests: requests,
        filters: _filters(),
        asOfUtc: DateTime.utc(2026, 6, 1),
      );
      expect(filtered, isA<Set<String>>());
      expect(filtered, {'only-id'});
    });

    group('activity recency', () {
      final asOfUtc = DateTime.utc(2026, 6, 10, 12);

      test('within 7 days keeps recent activity only', () {
        final recent = _request(
          id: 'recent',
          lastActivityAt: asOfUtc.subtract(const Duration(days: 1)),
        );
        final stale = _request(
          id: 'stale',
          lastActivityAt: asOfUtc.subtract(const Duration(days: 10)),
        );
        final filtered = filterRequestIds(
          requests: [recent, stale],
          filters: _filters(
            activityRecency: activityRecencyFilterWithinDays(7),
          ),
          asOfUtc: asOfUtc,
        );
        expect(filtered, {'recent'});
      });

      test('pinned exempt ids bypass activity recency', () {
        final stale = _request(
          id: 'pinned-old',
          lastActivityAt: asOfUtc.subtract(const Duration(days: 30)),
        );
        final filtered = filterRequestIds(
          requests: [stale],
          filters: _filters(
            activityRecency: activityRecencyFilterWithinDays(7),
          ),
          asOfUtc: asOfUtc,
          activityRecencyExemptIds: {'pinned-old'},
        );
        expect(filtered, {'pinned-old'});
      });

      test('compareConstellationBeaconRecency ranks activity before null', () {
        final byId = {
          'req-a': null,
          'post-a': asOfUtc,
        };
        expect(
          compareConstellationBeaconRecency(
            aId: 'post-a',
            bId: 'req-a',
            lastActivityAtById: byId,
          ),
          lessThan(0),
        );
        expect(
          compareConstellationBeaconRecency(
            aId: 'req-a',
            bId: 'post-a',
            lastActivityAtById: byId,
          ),
          greaterThan(0),
        );
      });

      test(
        'compareConstellationBeaconRecency uses id order when both null',
        () {
          expect(
            compareConstellationBeaconRecency(
              aId: 'req-a',
              bId: 'post-a',
              lastActivityAtById: const {},
            ),
            greaterThan(0),
          );
        },
      );
    });
  });
}
