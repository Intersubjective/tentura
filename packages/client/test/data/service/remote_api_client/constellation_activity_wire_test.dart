import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tentura/data/service/elapsed_clock_service.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/features/constellation/data/repository/constellation_activity_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_activity_case.dart';

import '../../../support/constellation_activity_wire_fixture.dart';
import '../../../support/fake_elapsed_clock_port.dart';
import 'retry_later_wire_support.dart';

// Far from any real "now", so a result that leans on the device wall clock
// cannot match by accident.
const _asOfText = '2019-03-04T05:06:40.250Z';
final _asOf = DateTime.utc(2019, 3, 4, 5, 6, 40, 250);
const _slotText = '2019-03-04T05:06:30.000Z';
final _slot = DateTime.utc(2019, 3, 4, 5, 6, 30);

Map<String, Object?> _oneEvent({String asOf = _asOfText, String id = 'U1'}) =>
    constellationActivityJson(
      asOf: asOf,
      events: [constellationActivityEventJson(id, 'B1', _slotText)],
    );

ConstellationActivityCase _case(
  RemoteApiService remote,
  FakeElapsedClockPort clock,
) => ConstellationActivityCase(ConstellationActivityRepository(remote), clock);

void main() {
  group('Field activity read over the real transport', () {
    test('keeps the exact UTC instants and the elapsed time at sending, '
        'whatever the device wall clock says', () async {
      Future<void> check() async {
        final clock = FakeElapsedClockPort(const Duration(seconds: 100));
        final server = constellationActivityServer((call, attempt) {
          clock.advance(const Duration(seconds: 8));
          return constellationActivityJson(
            asOf: _asOfText,
            events: [
              constellationActivityEventJson('U1', 'B1', _slotText),
              constellationActivityEventJson(
                'U2',
                'B2',
                '2019-03-04T05:06:10.000Z',
              ),
            ],
          );
        });

        final result = await withRemote(
          server.client,
          (remote) => _case(remote, clock).fetch(
            beaconIds: ['B1', 'B2'],
            replay: false,
          ),
        );

        expect(result!.asOf, _asOf);
        expect(result.asOf!.isUtc, isTrue);
        expect(result.sentAt, const Duration(seconds: 100));
        expect(result.events.map((e) => e.slot), [
          _slot,
          DateTime.utc(2019, 3, 4, 5, 6, 10),
        ]);
        expect(result.events.every((e) => e.slot.isUtc), isTrue);
      }

      await check();
      await withClock(
        Clock.fixed(DateTime.now().add(const Duration(days: 1))),
        check,
      );
    });

    test(
      'server time now is asOf plus the time since the request was sent',
      () async {
        final clock = FakeElapsedClockPort(const Duration(minutes: 3));
        final server = constellationActivityServer((call, attempt) {
          clock.advance(const Duration(seconds: 8));
          return _oneEvent();
        });

        final result = await withRemote(
          server.client,
          (remote) =>
              _case(remote, clock).fetch(beaconIds: ['B1'], replay: false),
        );
        clock.advance(const Duration(seconds: 5));

        expect(
          result!.serverTimeAt(clock.elapsed),
          _asOf.add(const Duration(seconds: 13)),
        );
      },
    );

    for (final replay in [false, true]) {
      test(
        'a ${replay ? 'replay' : 'live'} read sends one call with the ids and '
        'the window, and keeps every event in answer order',
        () async {
          final server = constellationActivityServer(
            (call, attempt) => constellationActivityJson(
              asOf: _asOfText,
              events: [
                constellationActivityEventJson('U2', 'B2', _slotText),
                constellationActivityEventJson('U1', 'B1', _slotText),
                constellationActivityEventJson('U3', 'B1', _slotText),
              ],
            ),
          );

          final result = await withRemote(
            server.client,
            (remote) => _case(remote, FakeElapsedClockPort()).fetch(
              beaconIds: ['B1', 'B2'],
              replay: replay,
            ),
          );

          expect(server.calls.map((c) => c.operation), [
            constellationActivityOperation,
          ]);
          expect(server.calls.single.vars, {
            'beaconIds': ['B1', 'B2'],
            'replay': replay,
          });
          expect(
            result!.events.map((e) => (e.personId, e.beaconId, e.slot)),
            [('U2', 'B2', _slot), ('U1', 'B1', _slot), ('U3', 'B1', _slot)],
          );
        },
      );
    }

    test('skips an event with an unreadable time or a blank id and keeps the '
        'others', () async {
      final server = constellationActivityServer(
        (call, attempt) => constellationActivityJson(
          asOf: _asOfText,
          events: [
            constellationActivityEventJson('U1', 'B1', _slotText),
            constellationActivityEventJson('U2', 'B1', 'not-a-time'),
            constellationActivityEventJson(' ', 'B1', _slotText),
            constellationActivityEventJson('U3', '', _slotText),
            constellationActivityEventJson('U4', 'B1', _slotText),
          ],
        ),
      );

      final result = await withRemote(
        server.client,
        (remote) => _case(remote, FakeElapsedClockPort()).fetch(
          beaconIds: ['B1'],
          replay: false,
        ),
      );

      expect(result!.events.map((e) => e.personId), ['U1', 'U4']);
    });

    for (final (name, failure) in <(String, http.Response Function())>[
      ('a transport error', () => throw http.ClientException('offline')),
      (
        'a rate-limit answer',
        () => jsonResponse({
          'errors': [
            {
              'message': 'Too many requests, please slow down and retry later',
              'extensions': {'code': '1005', 'path': ''},
            },
          ],
        }),
      ),
    ]) {
      test('$name reaches the caller and the next read sends again', () async {
        var failing = true;
        final server = stubServer(
          (call, attempt) => failing
              ? failure()
              : jsonResponse({
                  'data': {
                    '__typename': 'query_root',
                    'constellationActivity': _oneEvent(),
                  },
                }),
        );

        await withRemote(server.client, (remote) async {
          final activity = _case(remote, FakeElapsedClockPort());
          await expectLater(
            activity.fetch(beaconIds: ['B1'], replay: false),
            throwsA(anything),
          );
          final sentBefore = server.calls.length;
          expect(sentBefore, greaterThan(0));

          failing = false;
          final result = await activity.fetch(
            beaconIds: ['B1'],
            replay: false,
          );

          expect(server.calls, hasLength(sentBefore + 1));
          expect(result!.events.single.personId, 'U1');
        });
      });
    }

    test('an empty id list sends nothing and yields no events', () async {
      final server = constellationActivityServer(
        (call, attempt) => _oneEvent(),
      );

      final result = await withRemote(
        server.client,
        (remote) => _case(remote, FakeElapsedClockPort()).fetch(
          beaconIds: const [],
          replay: false,
        ),
      );

      expect(server.calls, isEmpty);
      expect(result?.events ?? const [], isEmpty);
      expect(result?.asOf, isNull);
    });

    test(
      'is not cached: a repeated read asks again and holds the new answer',
      () async {
        const laterText = '2019-03-04T05:07:20.250Z';
        final server = constellationActivityServer(
          (call, attempt) =>
              attempt == 1 ? _oneEvent() : _oneEvent(asOf: laterText, id: 'U2'),
        );

        await withRemote(server.client, (remote) async {
          final activity = _case(remote, FakeElapsedClockPort());
          final first = await activity.fetch(beaconIds: ['B1'], replay: false);
          final second = await activity.fetch(beaconIds: ['B1'], replay: false);

          expect(server.calls, hasLength(2));
          expect(first!.events.single.personId, 'U1');
          expect(second!.asOf, DateTime.utc(2019, 3, 4, 5, 7, 20, 250));
          expect(second.events.single.personId, 'U2');
        });
      },
    );
  });

  group('production elapsed clock', () {
    test('is non-negative, never goes back and does move forward', () {
      final clock = ElapsedClockService();
      final first = clock.elapsed;
      expect(first, greaterThanOrEqualTo(Duration.zero));

      // Spins until the reading changes; the bound only stops a stuck clock.
      final bound = Stopwatch()..start();
      var previous = first;
      while (previous == first && bound.elapsed < const Duration(seconds: 2)) {
        final next = clock.elapsed;
        expect(next, greaterThanOrEqualTo(previous));
        previous = next;
      }

      expect(previous, greaterThan(first));
    });
  });
}
