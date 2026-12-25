// The Forward page over the real path: only HTTP is faked, so the Ferry
// mappers, repositories, use cases, cubit and widgets under test are the
// production ones.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../../support/fake_app_navigator.dart';
import '../../../support/phone_surface.dart';
import '../../../support/remote_wire_harness.dart';
import '../../../support/test_forward_case.dart';
import '../../../support/test_realtime_sync.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import '../../people_tags/people_tags_json_fixture.dart';
import 'forward_transparency_harness.dart';
import 'forward_transparency_wire_fixture.dart';

const kWideForwardSurface = Size(1440, 900);

/// One `forwardCandidates` row as the server sends it. [kind] is the reach:
/// `direct`, `via_connection`, `via_request` or `wider`.
Map<String, dynamic> wireForwardPerson(
  String id,
  String name, {
  String kind = 'direct',
  String description = '',
  String? viaName,
  DateTime? pausedUntil,
  double score = 50,
}) {
  final direct = kind == 'direct';
  return {
    '__typename': 'v2_user',
    'id': id,
    'displayName': name,
    'handle': null,
    'description': description,
    'my_vote': direct ? 1 : 0,
    'trusts_viewer': direct,
    'is_mutual_friend': direct,
    'shares_active_context': false,
    'image': null,
    'scores': [
      {'src_score': score, 'dst_score': score},
    ],
    'user_presence': null,
    'user_availability': pausedUntil == null
        ? null
        : {
            'is_limited': true,
            'resume_on': pausedUntil.toIso8601String().substring(0, 10),
          },
    'forward_reach': {
      'kind': kind,
      'via_count': viaName == null ? 0 : 1,
      'via': [
        if (viaName != null)
          {'id': 'Uvia000000001', 'displayName': viaName, 'image': null},
      ],
      'shared_request_id': null,
      'shared_request_title': null,
    },
  };
}

/// Mutable server state behind the Forward page.
class ForwardScreenWire {
  ForwardScreenWire({required this.people});

  List<Map<String, dynamic>> people;

  /// `BeaconInvolvement` lists by field name, e.g. `forwardedToIds`.
  final involvement = <String, List<Object>>{};

  /// Own tag name → member ids; the tag id is `T-<name>`.
  final tags = <String, List<String>>{};

  /// Every request the page sent.
  final sent = <WireSent>[];

  /// Operation name → GraphQL error.
  final errors = <String, Map<String, dynamic>>{};

  /// Extra or overriding responses by operation name.
  final responses = <String, Map<String, dynamic>>{};

  late final ForwardCubit cubit;
  late final TestRealtimeSyncPort realtime;
  late final FakeAppNavigator navigator;

  Iterable<WireSent> sentNamed(String operation) =>
      sent.where((r) => r.operationName == operation);

  /// Adds the viewer's own forward to [recipientId].
  void forwardedByMe(
    String recipientId, {
    DateTime? readAt,
    bool onward = false,
    String note = '',
  }) {
    involvement
        .putIfAbsent('forwardedToIds', () => [])
        .add(
          recipientId,
        );
    involvement.putIfAbsent('myForwardedRecipients', () => []).add({
      '__typename': 'v2_MyForwardedRecipient',
      'edgeId': 'E-$recipientId',
      'recipientId': recipientId,
      'note': note,
      'readAt': readAt?.toIso8601String(),
      'hasOnwardChild': onward,
      'recipientRejected': false,
    });
  }

  Map<String, dynamic> _respond(WireSent request) {
    final name = request.operationName;
    if (responses[name] case final response?) return response;
    return switch (name) {
      'ForwardCandidatesFetch' => {
        '__typename': 'query_root',
        'forwardCandidates': people,
      },
      'BeaconInvolvementData' => {
        '__typename': 'query_root',
        'beaconInvolvement': {
          '__typename': 'v2_BeaconInvolvement',
          for (final field in const [
            'forwardedToIds',
            'helpOfferedIds',
            'withdrawnIds',
            'rejectedIds',
            'watchingIds',
            'onwardForwarderIds',
            'declinedOfferIds',
            'myForwardedRecipients',
          ])
            field: involvement[field] ?? const <Object>[],
        },
      },
      'PersonTags' => {
        '__typename': 'query_root',
        'personTags': [
          for (final (i, tag) in tags.keys.indexed)
            {
              ...personTagWireFixture(id: 'T-$tag', name: tag, ord: i + 1),
              'count': tags[tag]!.length,
            },
        ],
      },
      'PersonTagMemberships' => {
        '__typename': 'query_root',
        'personTagMemberships': [
          for (final MapEntry(key: tag, value: ids) in tags.entries)
            {
              '__typename': 'v2_PersonTagMembership',
              'tagId': 'T-$tag',
              'personIds': ids,
              'inherited': <Object>[],
            },
        ],
      },
      'PersonAutoTags' => {
        '__typename': 'query_root',
        'personAutoTags': <Object>[],
      },
      _ =>
        forwardTransparencyWireResponses[name] ?? {'__typename': 'query_root'},
    };
  }

  /// Opens the Forward page and runs [body] on it.
  Future<void> run(
    WidgetTester tester,
    Future<void> Function() body, {
    Size size = kPhoneSurface,
    Locale locale = const Locale('ru'),
    double textScale = 1,
    Set<String> initialTagIds = const {},
  }) async {
    await tester.binding.setSurfaceSize(size);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(() {
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      return tester.binding.setSurfaceSize(null);
    });
    navigator = registerFakeAppNavigator();
    await withRemoteWire(
      const {},
      sent,
      (remote) async {
        final sync = buildTestRealtimeSync();
        realtime = sync.port;
        final beacons = BeaconRepository(remote, realtime);
        final forwards = ForwardRepository(remote, beacons, realtime);
        final peopleTags = PeopleTagsCase(
          PeopleTagsRepository(remote),
          sync.case_,
          env: const Env(),
          logger: Logger('ForwardScreenWire'),
        );
        GetIt.I.registerSingleton<PeopleTagsCase>(peopleTags);
        addTearDown(() async {
          await GetIt.I.unregister<PeopleTagsCase>();
          await peopleTags.dispose();
          await forwards.dispose();
          await beacons.dispose();
          await realtime.dispose();
        });
        cubit = ForwardCubit(
          beaconId: forwardRequestId,
          forwardCase: buildTestForwardCase(
            forwards,
            accountId: forwardViewer.id,
          ),
          effects: FakeUiEffectPort(),
          checkForwardPermission: true,
          initialTagIds: initialTagIds,
        );
        addTearDown(cubit.close);
        await pumpForwardTransparencyPage(
          tester,
          cubit: cubit,
          locale: locale,
        );
        await body();
      },
      errorFor: (request) => errors[request.operationName],
      responseFor: (request) async => _respond(request),
      sessionSubject: forwardViewer.id,
      deferClose: addTearDown,
    );
  }
}

Finder forwardRow(String id) =>
    find.byKey(TestIds.key(TestIds.forwardRecipient(id)));

Finder forwardCheckbox(String id) =>
    find.byKey(TestIds.key(TestIds.forwardRecipientCheckbox(id)));
