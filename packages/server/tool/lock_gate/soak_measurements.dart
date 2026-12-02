import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/data/repository/shared_phantom_sql.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/use_case/constellation_field_case.dart';
import 'package:tentura_server/domain/use_case/forward_candidates_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/people_tags_case.dart';

import 'soak_actions.dart';

final class SoakMeasurements {
  SoakMeasurements._(this.db, this.port, this.settings);

  static Future<SoakMeasurements> open(
    Connection db,
    int port,
  ) async {
    final settings = await db.execute('''
SELECT current_setting('deadlock_timeout'),
       current_setting('log_lock_waits'),
       current_setting('tentura.owner_scope_enforce')
''');
    final (timeout, waits, ownerScope) = switch (settings.single) {
      [String timeout, String waits, String ownerScope] => (
        timeout,
        waits,
        ownerScope,
      ),
      _ => throw StateError('Invalid PostgreSQL settings response'),
    };
    return SoakMeasurements._(db, port, {
      'deadlock_timeout': timeout,
      'log_lock_waits': waits,
      'assert_owner_scope': ownerScope,
    });
  }

  final Connection db;
  final int port;
  final Map<String, String> settings;

  Future<int> deadlockCount() async {
    final rows = await db.execute('''
SELECT deadlocks FROM pg_stat_database WHERE datname = current_database()
''');
    return switch (rows.single) {
      [final int count] => count,
      _ => throw StateError('Invalid PostgreSQL deadlock count'),
    };
  }

  Future<int> deadlockDelta(int before) async {
    // Statistics are flushed asynchronously by the action backends.
    await Future<void>.delayed(const Duration(seconds: 1));
    return await deadlockCount() - before;
  }

  Future<List<Map<String, Object>>> deadlocks(
    DateTime since,
    Set<String> backends,
  ) async {
    final container =
        Platform.environment['TENTURA_TEST_PG_LOG_CONTAINER'] ??
        (port == 5433 ? 'postgres-test' : 'postgres');
    final result = await Process.run('timeout', [
      '--kill-after=2s',
      '8s',
      'docker',
      'logs',
      '--since',
      since.toIso8601String(),
      container,
    ]);
    if (result.exitCode != 0) {
      throw StateError('Cannot read PostgreSQL logs: ${result.stderr}');
    }

    final entries = RegExp(
      r'^.*\[(\d+)\][ \t]+ERROR:[ \t]+deadlock detected[^\n]*\n'
      r'[^\n]*\[\1\][ \t]+DETAIL:([^\n]*\n(?:[ \t][^\n]*\n)*)',
      multiLine: true,
    );
    final processes = RegExp(r'^[ \t]+Process (\d+):[ \t]*', multiLine: true);
    final reports = <Map<String, Object>>[];
    for (final entry in entries.allMatches(
      '${result.stdout}\n${result.stderr}',
    )) {
      final detail = entry.group(2) ?? '';
      final callers = processes.allMatches(detail).toList();
      if (!callers.any((caller) => backends.contains(caller.group(1)))) {
        continue;
      }
      final statements = [
        for (final (index, caller) in callers.indexed)
          detail
              .substring(caller.end, callers.elementAtOrNull(index + 1)?.start)
              .trim(),
      ];
      if (statements.length < 2 || statements.any((text) => text.isEmpty)) {
        throw StateError('Incomplete PostgreSQL deadlock detail');
      }
      reports.add({'statements': statements});
    }
    return reports;
  }

  Future<Map<String, String>> checkInvariants(
    SoakActions fixture,
    List<SoakAction> successful,
  ) async {
    final tagRows = await db.execute(
      'SELECT owner_id, tag_id, phantom_id FROM public.phantom_tag_member',
    );
    final pinRows = await db.execute('''
SELECT viewer_id, phantom_id FROM public.constellation_anchor
WHERE phantom_id IS NOT NULL AND tombstone_at IS NULL
''');
    final tags = {
      for (final row in tagRows) (row[0], row[1], row[2]),
    };
    final pins = {for (final row in pinRows) (row[0], row[1])};
    var keptTags = true;
    var keptPins = true;
    for (final action in successful) {
      if (action.contact case final contact?) {
        if (action.path == SoakPath.tag &&
            !tags.contains((action.owner.id, action.owner.tag, contact.id))) {
          keptTags = false;
        }
        if (action.path == SoakPath.pin &&
            !pins.contains((action.owner.id, contact.id))) {
          keptPins = false;
        }
      }
    }

    final merges = await _noRows('''
SELECT phantom_id FROM public.phantom_merge
WHERE undone_at IS NULL GROUP BY phantom_id HAVING count(*) > 1
''');
    final leases = await _noRows('''
SELECT id FROM public.phantom_merge_job
WHERE state NOT IN ('done', 'queued') AND lease_until < now()
''');
    final trust = await _noRows('''
WITH pairs AS (
  SELECT subject, object FROM public.vote_user WHERE amount > 0
  UNION SELECT subject, object FROM public.user_trust_edge
)
SELECT pairs.subject, pairs.object FROM pairs
CROSS JOIN LATERAL public.trust_fold_pair(pairs.subject, pairs.object) expected
LEFT JOIN public.user_trust_edge edge USING (subject, object)
WHERE abs(coalesce(edge.trust_w, 0) - expected.trust_w) > 0.000001
   OR abs(coalesce(edge.target_w, 0) - expected.trust_w) > 0.000001
''');
    final privacy = await _checkPrivacy(fixture);
    return {
      for (final (name, passed) in [
        ('at most one merge per phantom', merges),
        ('no job stuck past its lease', leases),
        ('no lost tag membership', keptTags),
        ('no lost pin', keptPins),
        ('trust rows match votes', trust),
        ('privacy suite', privacy),
      ])
        name: passed ? 'pass' : 'fail',
    };
  }

  Future<bool> _noRows(String query) async => (await db.execute(query)).isEmpty;

  Future<bool> _checkPrivacy(SoakActions fixture) async {
    bool exposed(String surface) {
      stderr.writeln('Privacy check found a private contact in $surface');
      return false;
    }

    try {
      if (!await _hasuraKeepsPrivateContactsScoped()) {
        return exposed('Hasura metadata');
      }
      final schema = graphqlSchema;
      final document = await File.fromUri(
        Platform.script.resolve('soak_privacy.graphql'),
      ).readAsString();
      final sharedRequest = fixture.requests.values.first;
      for (final viewer in fixture.owners) {
        final foreign = {
          for (final entry in fixture.contacts.entries)
            if (entry.key != viewer) ...[
              entry.key.privateNote,
              for (final contact in entry.value) ...[contact.id, contact.name],
            ],
        };
        final graph = await db.execute(
          Sql.named('''
SELECT src, dst FROM public.graph(
  @viewer::text, @context::text, true,
  json_build_object('x-hasura-user-id', @viewer::text)
)
'''),
          parameters: {
            'viewer': viewer.id,
            'context': kConstellationContext,
          },
        );
        if (graph.any((row) => row.any(foreign.contains))) {
          return exposed('graph()');
        }
        final field = await getIt<ConstellationFieldCase>().load(
          viewerId: viewer.id,
          context: kConstellationContext,
        );
        if (field.phantoms.any(
              (person) =>
                  foreign.contains(person.id) ||
                  foreign.contains(person.displayName),
            ) ||
            field.peers.any((peer) => foreign.contains(peer.id))) {
          return exposed('the Field');
        }
        // D2 permits the separate, restricted shared-contact projection.
        // The owner-only and peer projections above may never contain it.
        if (field.foreignPhantoms.isNotEmpty) {
          final shareable = await db.execute(
            Sql.named('''
SELECT p.id, p.owner_id, p.display_name FROM public.phantom p
WHERE ${visibleSharedPhantomPredicateSql(
              viewerSql: '@viewer::text',
              contextSql: '@context::text',
            )}
'''),
            parameters: {
              'viewer': viewer.id,
              'context': kConstellationContext,
            },
          );
          final eligible = {
            for (final row in shareable) (row[0], row[1], row[2]),
          };
          if (field.foreignPhantoms.any(
            (person) => !eligible.contains((
              person.id,
              person.ownerId,
              person.displayName,
            )),
          )) {
            return exposed('the shared Field projection');
          }
        }
        final candidates = await getIt<ForwardCandidatesCase>().fetch(
          viewerId: viewer.id,
          context: kConstellationContext,
        );
        if (candidates.any((person) => foreign.contains(person.id))) {
          return exposed('forward candidates');
        }
        final tags = await getIt<PeopleTagsCase>().memberships(
          ownerId: viewer.id,
        );
        if (tags.any((tag) => tag.personIds.any(foreign.contains))) {
          return exposed('people tags');
        }
        final invites = await db.execute(
          Sql.named('''
SELECT id FROM public.invitation
WHERE user_id <> @viewer AND phantom_id IS NOT NULL AND invited_id IS NULL
'''),
          parameters: {'viewer': viewer.id},
        );
        if (invites.isEmpty) return exposed('the invitee fixture');
        for (final row in invites) {
          final code = switch (row) {
            [final String code] => code,
            _ => throw StateError('Invalid collision fixture invite'),
          };
          final Object? reads = await schema.parseAndExecute(
            document,
            variableValues: {'invite': code, 'request': sharedRequest},
            globalVariables: {kGlobalInputQueryJwt: JwtEntity(sub: viewer.id)},
          );
          if (reads case {
            'invitationById': {'phantom_id': null, 'addressee_name': null},
            'beaconForwardGraph': Map<String, Object?>(),
            'attentionFeed': Map<String, Object?>(),
          }) {
            if (foreign.any(jsonEncode(reads).contains)) {
              return exposed('invite, Request forward or attention reads');
            }
          } else {
            return exposed('invite, Request forward or attention reads');
          }
          for (final request in [null, sharedRequest]) {
            final preview = await getIt<InvitationCase>().preview(
              code: code,
              callerUserId: viewer.id,
              requestId: request,
            );
            final response = jsonEncode(preview.toJson());
            if (foreign.any(response.contains)) {
              return exposed('invite preview');
            }
          }
        }
      }
      return true;
    } on Exception catch (error) {
      stderr.writeln('Privacy check failed: ${error.runtimeType}');
      return false;
    }
  }

  Future<bool> _hasuraKeepsPrivateContactsScoped() async {
    final metadata = await File.fromUri(
      Platform.script.resolve('../../../../hasura/metadata.json'),
    ).readAsString();
    switch (jsonDecode(metadata)) {
      case {'metadata': {'sources': final List<Object?> sources}}:
        for (final source in sources) {
          if (source case {'tables': final List<Object?> tables}) {
            for (final table in tables) {
              if (table case {'table': {'name': final String name}}) {
                if (name.startsWith('phantom')) return false;
                if (table case {
                  'select_permissions': final List<Object?> rules,
                } when name == 'invitation') {
                  for (final rule in rules) {
                    if (rule case {'permission': {'columns': final columns}}) {
                      final exposesPrivate =
                          columns == '*' ||
                          (columns is List<Object?> &&
                              columns.any(
                                (column) =>
                                    column == 'phantom_id' ||
                                    column == 'addressee_name',
                              ));
                      if (exposesPrivate &&
                          switch (rule) {
                            {
                              'permission': {
                                'filter': {
                                  'user_id': {'_eq': 'X-Hasura-User-Id'},
                                },
                              },
                            } =>
                              false,
                            _ => true,
                          }) {
                        return false;
                      }
                    }
                  }
                }
              }
            }
          }
        }
        return true;
      default:
        return false;
    }
  }
}
