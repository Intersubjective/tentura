import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/features/capability/data/repository/capability_repository.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'fake_app_navigator.dart';
import 'people_tags_widget_harness.dart';
import 'profile_reach_wire.dart';
import 'profile_screen_harness.dart';
import 'profile_tier_findings.dart';
import 'remote_wire_harness.dart';

const evidenceOperation = 'CapabilityTagEvidence';
const confirmer = Profile(id: 'U-confirmer', displayName: 'Rina Novak');
const forwarder = Profile(id: 'U-forwarder', displayName: 'Sam Patel');
const airportRequest = (id: 'request-airport', title: 'Airport pickup');

Map<String, dynamic> evidenceEvent({
  required String kind,
  required int day,
  Profile? actor,
  ({String id, String title})? request,
  bool canReadRequest = true,
}) => {
  '__typename': 'v2_TagEvidenceEvent',
  'kind': kind,
  'actorUserId': actor?.id,
  'actorVisible': actor != null,
  'occurredAt': DateTime.utc(2026, 12, day).toIso8601String(),
  'beacon': request == null
      ? null
      : {
          '__typename': 'v2_TagEvidenceBeacon',
          'id': request.id,
          'title': request.title,
        },
  'beaconVisible': canReadRequest,
  'role': switch (kind) {
    'outcome_confirmation' => 'confirmer',
    'forward' => 'forwarder',
    'seed' => 'picker',
    _ => throw ArgumentError.value(kind),
  },
  'tier': kind == 'outcome_confirmation' ? 'networkOutcome' : 'networkSeed',
};

Map<String, dynamic> evidencePage(
  List<Map<String, dynamic>> events, {
  String? nextCursor,
}) => {
  '__typename': 'query_root',
  'capabilityTagEvidence': {
    '__typename': 'v2_TagEvidencePage',
    'events': events,
    'nextCursor': nextCursor,
  },
};

Future<void> withProfileEvidenceWire(
  WidgetTester tester, {
  required Map<String, Map<String, dynamic>> pages,
  required Future<void> Function(List<WireSent>, FakeAppNavigator) exercise,
  Locale locale = const Locale('en'),
}) async {
  const explanation = 'Evidence summary for the selected tag.';
  final profilesById = {
    for (final profile in [tierProfile, confirmer, forwarder])
      profile.id: profile,
  };
  final sent = <WireSent>[];
  final navigator = registerFakeAppNavigator();
  final responses = <String, Map<String, dynamic>>{
    'PersonCapabilityCues': {
      '__typename': 'query_root',
      'personCapabilityCues': {
        '__typename': 'v2_v2_PersonCapabilityCuesPayload',
        'privateLabels': <String>[],
        'forwardReasonsByMe': <Object>[],
        'commitRoles': <Object>[],
        'closeAckByMe': <Object>[],
        'closeAckAboutMe': <Object>[],
        'viewerVisible': <Object>[],
      },
    },
    'SubjectiveTags': {
      '__typename': 'query_root',
      'subjectiveTags': [
        {
          '__typename': 'v2_TagProjection',
          'subjectUserId': tierProfile.id,
          'tagSlug': 'transport',
          'tier': 'networkOutcome',
        },
        {
          '__typename': 'v2_TagProjection',
          'subjectUserId': tierProfile.id,
          'tagSlug': 'pets',
          'tier': 'networkSeed',
        },
      ],
    },
    'TagExplanation': {
      '__typename': 'query_root',
      'tagExplanation': explanation,
    },
  };
  await withRemoteWire(
    responses,
    sent,
    (remote) async {
      final profiles = ProfileRepository(remote);
      addTearDown(profiles.dispose);
      final viewer = LoadedOwnProfile(tierViewer);
      addTearDown(viewer.close);
      final cubit = createWireProfileCubit(
        tierProfile.id,
        profiles,
        createCapabilities: (sync) {
          final capabilities = CapabilityRepository(remote, sync);
          addTearDown(capabilities.dispose);
          GetIt.I.pushNewScope(
            init: (scope) => scope
              ..registerSingleton<CapabilityRepositoryPort>(capabilities)
              ..registerSingleton<ProfileRepositoryPort>(profiles),
          );
          addTearDown(GetIt.I.popScope);
          return capabilities;
        },
      );
      if (cubit.state.isLoading) {
        await cubit.stream.firstWhere((state) => !state.isLoading);
      }
      expect(cubit.state.hasLoadedIdentity, isTrue);
      await tester.pumpPeopleTagsWidget(
        profileTestApp(
          viewer: viewer,
          locale: locale,
          home: BlocProvider<ProfileViewCubit>.value(
            value: cubit,
            child: const Scaffold(
              body: TenturaContentColumn(
                child: CustomScrollView(slivers: [ProfileViewBody()]),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapEvidenceControl(
        tester,
        helpChip(lookupL10n(locale), CapabilityTag.transport),
      );
      expect(inside(detailsSheet, evidenceText(explanation)), findsOneWidget);
      expect(tester.takeException(), isNull);
      await exercise(sent, navigator);
    },
    responseFor: (request) async => switch (request.operationName) {
      evidenceOperation => pages[request.variables['cursor'] ?? '']!,
      'UserFetchById' => profileReachWire(
        profilesById[request.variables['id']]!,
      ),
      'UsersFetchByIds' => {
        '__typename': 'query_root',
        'user': [
          for (final id in request.variables['ids'] as List<dynamic>)
            profileReachWire(profilesById[id]!)['user_by_pk'],
        ],
      },
      _ => responses[request.operationName]!,
    },
  );
}

Finder evidenceText(String text) => find.textContaining(
  RegExp(RegExp.escape(text), caseSensitive: false),
  findRichText: true,
);

Future<void> tapEvidenceControl(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> openEvidenceDetails(WidgetTester tester, {Finder? action}) =>
    tapEvidenceControl(
      tester,
      inside(
        detailsSheet,
        action ?? find.text('View details', findRichText: true),
      ),
    );

/// The smallest container shared by the event text and its date. This scopes
/// assertions to the event, independent of which list/row widgets lay it out.
Finder evidenceRow(Finder text, String date, {Finder? separateFrom}) {
  final day = evidenceText(date);
  expect(text, findsOneWidget);
  expect(day, findsOneWidget);
  final dayAncestors = <Element>{day.evaluate().single};
  day.evaluate().single.visitAncestorElements((element) {
    dayAncestors.add(element);
    return true;
  });
  final eventText = text.evaluate().single;
  var row = dayAncestors.contains(eventText) ? eventText : null;
  if (row == null) {
    eventText.visitAncestorElements((element) {
      if (!dayAncestors.contains(element)) return true;
      row = element;
      return false;
    });
  }
  expect(row, isNotNull, reason: 'Expected the date to accompany the event');
  if (separateFrom != null) {
    expect(separateFrom, findsOneWidget);
    final otherAncestors = <Element>{separateFrom.evaluate().single};
    separateFrom.evaluate().single.visitAncestorElements((element) {
      otherAncestors.add(element);
      return true;
    });
    expect(
      otherAncestors.contains(row),
      isFalse,
      reason: 'Different events must not share a row',
    );
    row!.visitAncestorElements((element) {
      if (otherAncestors.contains(element)) return false;
      row = element;
      return true;
    });
  }
  return find.byElementPredicate((element) => identical(element, row));
}

Finder actorAvatar(Profile actor) => find.byWidgetPredicate(
  (widget) => widget is TenturaAvatar && widget.profile.id == actor.id,
);
