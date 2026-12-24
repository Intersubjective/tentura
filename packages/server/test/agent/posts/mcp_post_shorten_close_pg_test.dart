@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/utils/id.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart' show JsonObject;
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_post_lifecycle_pg_fixture.dart';
import 'mcp_post_pg_fixture.dart';

// The author ends an open Post early (shorten) or now (close) over MCP with
// PostCase's rules; nobody else can, and no refusal changes the Post.
Future<void> main() => registerPostTests('post_shorten_close', (fixture) {
  late RequestPgFixture data;
  late String addressee;
  late String stranger;
  late String id;
  late ConfirmationGrant addresseeGrant;
  late ConfirmationGrant strangerGrant;

  setUp(() async {
    data = fixture();
    addressee = await peer(data, 'Addressee');
    stranger = await peer(data, 'Stranger');
    id = await publishedPost(data, [addressee]);
    addresseeGrant = await writeGrant(data, addressee);
    strangerGrant = await writeGrant(data, stranger);
  });

  DateTime fromNow(Duration offset) => DateTime.fromMillisecondsSinceEpoch(
    DateTime.now().toUtc().add(offset).millisecondsSinceEpoch ~/ 1000 * 1000,
    isUtc: true,
  );

  Future<DateTime> storedEnd() async =>
      (await postRow(data, id))['expires_at']! as DateTime;

  JsonObject end(DateTime at) => {'expires_at': at.toUtc().toIso8601String()};

  Future<void> expectAuthorOnly(
    String tool, {
    JsonObject args = const {},
  }) async {
    final before = await postRow(data, id);
    expect(before['status'], BeaconStatus.open.smallintValue);
    for (final grant in [addresseeGrant, strangerGrant]) {
      Future<String> call(String target, String operation) async {
        final response = await lifecycle(
          data,
          tool,
          target,
          as: grant,
          operation: operation,
          extra: args,
        );
        expect(
          refusal(response),
          anyOf(
            containsPair('error', containsPair('code', -32602)),
            containsPair('refusal', containsPair('code', 'post_unavailable')),
          ),
          reason: response.body,
        );
        expect(await postRow(data, id), before);
        // Include both text and structured content. Only a caller-supplied
        // operation key can differ between these independent writes.
        return response.body.replaceAll(operation, '<operation>');
      }

      expect(
        await call(id, 'probe-known'),
        await call(generateId('B'), 'probe-missing'),
      );
    }
  }

  group('shorten', () {
    test('the author sets an earlier end and it is stored exactly', () async {
      final target = fromNow(const Duration(hours: 2));
      expect(target.isBefore(await storedEnd()), isTrue);
      expectApplied(await lifecycle(data, shortenTool, id, extra: end(target)));
      expect(await storedEnd(), target);
      expect(
        (await postRow(data, id))['status'],
        BeaconStatus.open.smallintValue,
      );
    });

    test(
      'an end equal to or later than the current one is refused as an extension',
      () async {
        final current = await storedEnd();
        final before = await postRow(data, id);
        for (final at in [current, current.add(const Duration(hours: 1))]) {
          final refused = denied(
            await lifecycle(data, shortenTool, id, extra: end(at)),
          );
          expect(refused['code'], extensionCode, reason: '$at');
          expect(await postRow(data, id), before);
        }
      },
    );

    test('an end in the past is refused as an invalid lifetime', () async {
      final before = await postRow(data, id);
      final refused = denied(
        await lifecycle(
          data,
          shortenTool,
          id,
          extra: end(fromNow(const Duration(minutes: -5))),
        ),
      );
      expect(refused['code'], invalidLifetimeCode);
      expect(await postRow(data, id), before);
    });

    test(
      'an addressee or a stranger cannot shorten and the end is unchanged',
      () async {
        await expectAuthorOnly(
          shortenTool,
          args: end(fromNow(const Duration(hours: 1))),
        );
      },
    );
  });

  group('close', () {
    test(
      'the author closes the Post as the app’s PostClose does',
      () async {
        final control = await publishedPost(data, [addressee]);
        await appClose(data, control);
        expectApplied(await lifecycle(data, closeTool, id));
        final closed = await postRow(data, id);
        expect(closed['status'], BeaconStatus.closed.smallintValue);
        expect(closed['status'], (await postRow(data, control))['status']);
        expect(
          (await effects(data, id))['messages'],
          (await effects(data, control))['messages'],
          reason: 'The same closing notice as the app',
        );
      },
    );

    test(
      'a closed Post refuses a second close and a shorten as not open',
      () async {
        expectApplied(await lifecycle(data, closeTool, id));
        final before = await postRow(data, id);
        final counts = await effects(data, id);
        expect(
          denied(await lifecycle(data, closeTool, id))['code'],
          notOpenCode,
        );
        expect(
          denied(
            await lifecycle(
              data,
              shortenTool,
              id,
              extra: end(fromNow(const Duration(hours: 1))),
            ),
          )['code'],
          notOpenCode,
        );
        expect(await postRow(data, id), before);
        expect(await effects(data, id), counts);
      },
    );

    test(
      'an addressee or a stranger cannot close and the Post stays open',
      () async {
        await expectAuthorOnly(closeTool);
      },
    );
  });
});
