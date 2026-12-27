// The viewer's Quiet list in the client: the attention case and repository
// over the real Ferry link chain, answered with what the server sends.

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/exception/generic_exception.dart';

import '../../support/activity_quiet_forwards_client.dart';
import '../../support/activity_quiet_forwards_contract.dart';
import '../../support/attention_case_factory.dart';
import '../../support/remote_wire_harness.dart';

const _request = 'Bquiet0000001';
const _post = 'Bquiet0000002';
const _older = 'Bquiet0000003';
const _sam = 'Usam000000001';
const _sofia = 'Usofia0000001';

void main() {
  late List<WireSent> sent;
  late List<String> paths;

  setUp(() {
    sent = [];
    paths = [];
  });

  /// Runs [body] with the client of an account whose server answers with
  /// [respond], or refuses with the error [refusal].
  Future<void> withClient(
    Future<void> Function(ActivityQuietClient client) body, {
    Map<String, dynamic> Function(WireSent request)? respond,
    int? refusal,
  }) => withRemoteWire(
    const {},
    sent,
    (remote) async {
      final attention = buildAttentionCase(
        repository: AttentionRepository(remote),
      );
      try {
        await body(ActivityQuietClient(attention));
      } finally {
        await attention.dispose();
      }
    },
    requestPaths: paths,
    responseFor: (request) async =>
        respond?.call(request) ?? const <String, dynamic>{},
    errorFor: (_) => refusal == null ? null : wireCodeError(refusal),
  );

  test('a page arrives as the server tells it, asked of V2 once', () async {
    late KnownQuietPage page;
    await withClient(
      respond: (_) => wireQuietPage(
        [
          wireQuietItem(
            _request,
            at: '2026-12-21T09:30:15.250Z',
            senders: const {_sam: 'Sam', _sofia: 'Sofia'},
          ),
          // More people than the list names.
          wireQuietItem(
            _post,
            kind: QuietPageWire.post,
            senders: const {_sofia: 'Sofia'},
            totalDistinctSenders: 5,
          ),
        ],
        totalCount: 7,
        nextCursor: 'cursor-2',
      ),
      (client) async => page = await client.page(limit: 2),
    );

    expect(page.totalCount, 7);
    expect(page.nextCursor, 'cursor-2');
    expect(page.items, hasLength(2));
    final [request, post] = page.items;
    expect(request.beaconId, _request);
    expect(request.kind, BeaconKind.request);
    expect(request.at, DateTime.utc(2026, 12, 21, 9, 30, 15, 250));
    expect(request.senders, [
      (id: _sam, name: 'Sam'),
      (id: _sofia, name: 'Sofia'),
    ]);
    expect(request.totalDistinctSenders, 2);
    expect(post.beaconId, _post);
    expect(post.kind, BeaconKind.post);
    expect(post.at, DateTime.utc(2026, 12, 20, 8));
    expect(post.senders, [(id: _sofia, name: 'Sofia')]);
    expect(post.totalDistinctSenders, 5);

    expect(sent.single.variables[QuietPageWire.limit], 2);
    expect(sent.single.variables[QuietPageWire.cursor], isNull);
    expect(paths.single, endsWith('/api/v2/graphql'));
  });

  test('the next page is asked for with the cursor the server gave, '
      'unchanged', () async {
    // What a cursor holds is the server's business.
    const cursor = 'eyJ2IjoyLCJjcmVhdGVkQXQiOiIyMDI2In0_-=';
    late KnownQuietPage last;
    await withClient(
      respond: (request) => request.variables[QuietPageWire.cursor] == cursor
          ? wireQuietPage([wireQuietItem(_older)], totalCount: 2)
          : wireQuietPage(
              [wireQuietItem(_request)],
              totalCount: 2,
              nextCursor: cursor,
            ),
      (client) async {
        final first = await client.page(limit: 1);
        expect(first.items.single.beaconId, _request);
        last = await client.page(limit: 1, cursor: first.nextCursor);
      },
    );

    expect(last.items.single.beaconId, _older);
    expect(last.totalCount, 2);
    expect(last.nextCursor, isNull);
    expect(
      [for (final request in sent) request.variables[QuietPageWire.cursor]],
      [null, cursor],
    );
  });

  test('nothing in Quiet is an empty page, read anew each time', () async {
    var items = [wireQuietItem(_request)];
    await withClient(
      respond: (_) => wireQuietPage(items),
      (client) async {
        expect((await client.page()).items, hasLength(1));
        items = [];
        final page = await client.page();
        expect(page.items, isEmpty);
        expect(page.totalCount, 0);
        expect(page.nextCursor, isNull);
      },
    );
    expect(sent, hasLength(2));
  });

  test('a refusal by the server is an error, not an empty page', () async {
    const refusal = 1002;
    await withClient(
      refusal: refusal,
      (client) => expectLater(
        client.page,
        throwsA(
          isA<RemoteApiException>().having(
            (e) => e.code,
            'server code',
            '$refusal',
          ),
        ),
      ),
    );
    expect(sent, hasLength(1));
  });
}
