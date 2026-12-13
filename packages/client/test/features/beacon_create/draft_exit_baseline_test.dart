import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/ui/effect/ui_effect.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _author = 'Uviewer000001';
const _title = 'Help carry a piano upstairs';
const _original = 'A trolley would help.';
const _revised = 'Please bring two trolleys.';

void main() {
  for (final (screen, exitMethod) in [
    ('beacon_create_screen', '_leaveForm'),
    ('post_create_screen', '_close'),
  ]) {
    test(
      '$screen shares the persisted baseline between PopScope and the browser guard',
      () async {
        final source = await File(
          'lib/features/beacon_create/ui/screen/$screen.dart',
        ).readAsString();
        final guard = _method(source, '_updateUnsavedLeaveGuard');
        final pop = source
            .substring(source.indexOf('return PopScope('))
            .split('child: MultiBlocListener')
            .first;
        final exit = _method(
          source,
          exitMethod,
        ).split('TenturaConfirmDialog.show').first;
        const baseline = 'hasUnpersistedEdits';
        expect(
          (
            browserGuard: RegExp(
              r'setDirty\s*\([^)]*\.hasUnpersistedEdits',
            ).hasMatch(guard),
            systemBack:
                pop.contains(baseline) ||
                (pop.contains('$exitMethod(') && exit.contains(baseline)),
          ),
          (browserGuard: true, systemBack: true),
          reason:
              'The guard and system Back must both use the same persisted baseline before deciding whether to prompt.',
        );
      },
    );
  }

  for (final publish in [false, true]) {
    final action = publish ? 'Publish' : 'Discard';
    test(
      '$action ends a draft even when the last autosave was refused',
      () async {
        final wire = _DraftServer();
        final sent = <WireSent>[];
        final sync = buildTestRealtimeSync();
        addTearDown(sync.port.dispose);

        await withRemoteWire(
          {},
          sent,
          (remote) async {
            final repository = BeaconRepository(remote, sync.port);
            final desk = MyWorkRepository(remote);
            final effects = FakeUiEffectPort();
            final editor = BeaconCreateCubit(
              beaconCreateCase: buildBeaconCreateCase(beacons: repository),
              effects: effects,
            )..setAutosaveContext('');
            addTearDown(repository.dispose);
            addTearDown(editor.close);

            Future<List<({String id, String description})>> drafts() async {
              final result = await desk.fetchInit(userId: _author);
              return [
                for (final row in result.authoredNonArchived)
                  if (row.status == BeaconStatus.draft)
                    (id: row.id, description: row.description),
              ];
            }

            expect(await drafts(), isEmpty);
            editor
              ..setTitle(_title)
              ..setDescription(_original);
            await editor.flushAutosave();
            final id = editor.state.draftId!;
            expect(await drafts(), [(id: id, description: _original)]);
            expect(editor.hasUnpersistedEdits, isFalse);

            editor.setDescription(_revised);
            wire.refuseUpdate = true;
            await editor.flushAutosave();
            expect(
              sent
                  .where((r) => r.operationName == 'BeaconUpdateDraft')
                  .single
                  .variables['description'],
              _revised,
            );
            expect(await drafts(), [(id: id, description: _original)]);
            expect(editor.state.description, _revised);
            final dirtyAfterRefusal = editor.hasUnpersistedEdits;

            wire.refuseUpdate = false;
            if (publish) {
              effects.clear();
              await editor.makeLive(context: '');
              expect(
                editor.state.isLive,
                isTrue,
                reason:
                    'Publication must succeed before checking Drafts: ${effects.emitted.whereType<ShowError>().map((e) => e.error)}; ${sent.map((r) => r.operationName)}',
              );
              final live = await repository.fetchBeaconById(id);
              expect(
                (live.status, live.description),
                (BeaconStatus.open, _revised),
              );
            } else {
              await editor.discardDraft();
              expect(editor.state.draftId, isNull);
            }
            final terminal = sent
                .where(
                  (r) =>
                      r.operationName ==
                      (publish ? 'BeaconPublish' : 'BeaconDeleteById'),
                )
                .single;
            expect(terminal.variables['id'], id);
            expect(editor.hasUnpersistedEdits, isFalse);
            final afterTerminal = sent.length;

            // A route or lifecycle callback can still request a flush before
            // the editor is disposed. Neither an update of the old id nor a
            // create of a replacement draft may reach the transport.
            await editor.flushAutosave();
            expect(await drafts(), isEmpty);
            expect(sent.skip(afterTerminal).map((r) => r.operationName), [
              'MyWorkInit',
            ]);
            // A stale history entry may still carry draft_id. Reopening it
            // must not hydrate a draft or leave one for the next autosave.
            final reopened = BeaconCreateCubit(
              beaconCreateCase: buildBeaconCreateCase(beacons: repository),
              effects: FakeUiEffectPort(),
            )..setAutosaveContext('');
            addTearDown(reopened.close);
            final beforeReopen = sent.length;
            await reopened.loadDraft(id);
            expect(reopened.state.draftId, isNull);
            await reopened.flushAutosave();
            expect(await drafts(), isEmpty);
            expect(sent.skip(beforeReopen).map((r) => r.operationName), [
              'BeaconFetchById',
              'MyWorkInit',
            ]);
            expect(
              dirtyAfterRefusal,
              isTrue,
              reason:
                  'until the terminal action or a successful save, the refused revision was still unsaved',
            );
          },
          responseFor: wire.respond,
          errorFor: (request) =>
              wire.refuseUpdate && request.operationName == 'BeaconUpdateDraft'
              ? {
                  'message': 'Draft write refused',
                  'extensions': {'code': '1301'},
                }
              : null,
        );
      },
      timeout: const Timeout(Duration(seconds: 15)),
    );
  }
}

// A screen method ends at its class-level closing brace. Matching the
// declaration rather than a call keeps unrelated baseline reads out of scope.
String _method(String source, String name) => RegExp(
  '^  (?:void|Future<void>) $name\\([^]*?^  }',
  multiLine: true,
).firstMatch(source)!.group(0)!;

/// Test server state changes only in response to an observed HTTP mutation.
class _DraftServer {
  final _rows = <String, Map<String, Object?>>{};
  int _nextId = 0;
  bool refuseUpdate = false;

  Future<Map<String, dynamic>> respond(WireSent request) async {
    final id = request.variables['id'] as String?;
    switch (request.operationName) {
      case 'BeaconCreate':
        expect(request.variables['draft'], isTrue);
        final newId = 'Bdraft${++_nextId}';
        _rows[newId] = _row(newId, request.variables);
        return {'beaconCreate': _mutationRow(newId)};
      case 'BeaconFetchById':
        return {'beacon_by_pk': _rows[id]};
      case 'BeaconUpdateDraft':
        final row = _rows[id]!;
        expect(row['status'], BeaconStatus.draft.smallintValue);
        row['title'] = request.variables['title'];
        row['description'] = request.variables['description'];
        return {'beaconUpdateDraft': _mutationRow(id!)};
      case 'BeaconSetMedia':
        final row = _rows[id]!;
        expect(request.variables['imageIds'], isEmpty);
        row['cover_source'] = request.variables['coverSource'];
        return {
          'beaconSetMedia': {
            ..._mutationRow(id!),
            'coverSource': row['cover_source'],
          },
        };
      case 'BeaconPublish':
        final row = _rows[id]!;
        expect(row['status'], BeaconStatus.draft.smallintValue);
        row['status'] = BeaconStatus.open.smallintValue;
        return {'beaconPublish': _mutationRow(id!)};
      case 'BeaconDeleteById':
        return {
          '__typename': 'mutation_root',
          'beaconDeleteById': _rows.remove(id) != null,
        };
      case 'MyWorkInit':
        expect(request.variables['userId'], _author);
        return {
          '__typename': 'query_root',
          'authoredNonArchived': _rows.values.toList(),
          'helpOfferedNonArchived': <Map<String, Object?>>[],
          'archivedIdHints': <Map<String, Object?>>[],
          'obligationBeacons': <Map<String, Object?>>[],
        };
      default:
        throw StateError('Unexpected operation: ${request.operationName}');
    }
  }
}

Map<String, Object?> _mutationRow(String id) => {
  '__typename': 'v2_Beacon',
  'id': id,
};

Map<String, Object?> _row(String id, Map<String, dynamic> fields) => {
  '__typename': 'beacon',
  'id': id,
  'title': fields['title'],
  'description': fields['description'],
  'needs': '',
  'tags': '',
  'status': BeaconStatus.draft.smallintValue,
  'kind': 0,
  'forward_policy': 0,
  'cover_source': 0,
  'is_discoverable': true,
  'created_at': '2026-11-09T12:00:00Z',
  'updated_at': '2026-11-09T12:00:00Z',
  'beacon_images': [],
  'decision_admitted_helpers': [],
  'help_offers': [],
  'active_help_offers': [],
  'participant_help_offers': [],
  'post_draft_attachments': [],
  'admitted_helpers': [],
  'help_offers_aggregate': {'aggregate': null},
  'unanswered_help_offers': {'aggregate': null},
  'admitted_helpers_aggregate': {'aggregate': null},
  'author': {
    '__typename': 'user',
    'id': _author,
    'display_name': 'Alex',
    'description': '',
    'scores': <Map<String, Object?>>[],
  },
};
