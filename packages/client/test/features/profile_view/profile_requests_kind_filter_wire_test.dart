import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:logging/logging.dart';

import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon/ui/bloc/beacon_cubit.dart';
import 'package:tentura/features/beacon/ui/bloc/involved_beacon_cubit.dart';
import 'package:tentura/features/beacon/ui/screen/beacon_screen.dart';
import 'package:tentura/features/beacon/ui/screen/involved_beacon_screen.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/person_forward_row.dart';
import 'package:tentura/features/forward/domain/use_case/person_forward_case.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import '../../support/mock_stack_router_scope.dart';
import '../../support/profile_screen_harness.dart' show LoadedOwnProfile;
import '../../support/profile_shared_requests_wire.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart';

const _author = 'Uviewer000001';
const _recipient = sharedTargetId;
const _titles = ['Bring a ladder', 'Find a drill'];
const _post = 'Notes from the workshop';
const _authored = 'BeaconsFetchByUserId';
const _involved = 'BeaconsInvolvedWithAuthor';
const _timeout = Duration(seconds: 10);

void main() {
  for (final involved in [false, true]) {
    testWidgets(
      '${involved ? 'Profile involvement list' : 'Profile Requests list'} renders Requests, never the Post from the same author',
      (tester) async {
        final wire = _RequestsWire();
        await tester.runAsync(
          () => wire.open((remote) async {
            await _openList(tester, remote, involved: involved);
            expect(find.text(_post, skipOffstage: false), findsNothing);
            for (final title in _titles) {
              expect(find.text(title), findsOneWidget);
            }
            expect(find.byType(BeaconCardShell), findsNWidgets(2));
            wire.expectRequestPredicate(involved ? _involved : _authored);
          }),
        );
      },
    );
  }

  test(
    'Person Forward loads sent Requests but does not offer a sent Post',
    () async {
      final wire = _RequestsWire();
      await wire.open((remote) async {
        final sync = buildTestRealtimeSync();
        final beacons = BeaconRepository(remote, sync.port);
        final forwards = ForwardRepository(remote, beacons, sync.port);
        final auth = StreamingAuthLocal(_author);
        final names = ContactNameStore();
        final contacts = ContactsCase(
          FakeContactsRepository(),
          buildTestAuthCase(auth, EmptyAuthRemote()),
          names,
          sync.case_,
          env: const Env(),
          logger: Logger('Person Forward contacts'),
        );
        GetIt.I.registerSingleton<ContactNameStore>(names);
        final forward = PersonForwardCase(
          forwards,
          beacons,
          _RecipientProfiles(),
          auth,
          contacts,
          env: const Env(),
          logger: Logger('Person Forward Requests'),
        );
        try {
          final loaded = await forward.load(_recipient).timeout(_timeout);
          expect(
            loaded.rows.map((row) => row.beacon.title),
            unorderedEquals(_titles),
          );
          expect(
            loaded.rows.map((row) => row.block),
            everyElement(PersonForwardBlock.alreadySent),
          );
          wire.expectRequestPredicate(_authored);
        } finally {
          await contacts.dispose();
          await GetIt.I.unregister<ContactNameStore>();
          await names.dispose();
          await auth.dispose();
          await forwards.dispose();
          await beacons.dispose();
          await sync.port.dispose();
        }
      });
    },
  );

  for (final (language, copy) in [
    ('ru', 'Запросов пока нет'),
    ('en', 'There are no requests yet'),
  ]) {
    testWidgets(
      'empty profile Requests use the localized Requests message ($language)',
      (tester) async {
        final wire = _RequestsWire(empty: true);
        await tester.runAsync(
          () => wire.open((remote) async {
            await _openList(tester, remote, locale: Locale(language));
            expect(
              find.descendant(
                of: find.byType(TenturaEmptyState),
                matching: find.text(copy),
              ),
              findsOneWidget,
            );
            expect(find.byType(BeaconCardShell), findsNothing);
            wire.expectRequestPredicate(_authored);
          }),
        );
      },
    );
  }
}

Future<void> _openList(
  WidgetTester tester,
  RemoteApiService remote, {
  bool involved = false,
  Locale locale = const Locale('en'),
}) async {
  final sync = buildTestRealtimeSync();
  final auth = StreamingAuthLocal(_recipient);
  final viewer = LoadedOwnProfile(const Profile(id: _recipient));
  final beacons = BeaconRepository(remote, sync.port);
  final effects = FakeUiEffectPort();
  final screen = ScreenCubit(effects);
  final authored = BeaconCubit(
    profileId: _author,
    beaconRepository: beacons,
    authLocalRepository: auth,
    effects: effects,
  );
  final seeAll = InvolvedBeaconCubit(
    authorId: _author,
    beaconRepository: beacons,
    authLocalRepository: auth,
    effects: effects,
  );
  addTearDown(() async {
    await authored.close();
    await seeAll.close();
    await screen.close();
    await viewer.close();
    await beacons.dispose();
    await auth.dispose();
    await sync.port.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: wrapWithMockStackRouter(
        TenturaResponsiveScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: authored),
              BlocProvider.value(value: seeAll),
              BlocProvider.value(value: screen),
              BlocProvider<ProfileCubit>.value(value: viewer),
            ],
            child: involved
                ? const InvolvedBeaconScreen(id: _author)
                : const BeaconScreen(id: _author),
          ),
        ),
      ),
    ),
  );
  if (involved) {
    if (seeAll.state.isLoading) {
      await seeAll.stream
          .firstWhere((state) => !state.isLoading)
          .timeout(_timeout);
    }
    expect(seeAll.state.loadError, isNull);
  } else {
    if (authored.state.isLoading) {
      await authored.stream
          .firstWhere((state) => !state.isLoading)
          .timeout(_timeout);
    }
    expect(authored.state.loadError, isNull);
  }
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

class _RequestsWire {
  _RequestsWire({this.empty = false});

  final bool empty;
  final sent = <WireSent>[];
  final requestPredicates = <String, bool>{};

  Future<void> open(
    Future<void> Function(RemoteApiService) body,
  ) => withRemoteWire(
    {},
    sent,
    body,
    responseFor: (request) async => switch (request.operationName) {
      _authored || _involved => {
        '__typename': 'query_root',
        'beacon': [
          if (!empty &&
              request.variables['user_id'] == _author &&
              (request.operationName == _authored ||
                  request.variables['viewer_id'] == _recipient))
            for (final (i, title) in [..._titles, _post].indexed)
              {
                ...sharedRequestWireRow('Bwork000000$i', title),
                'kind': i < _titles.length
                    ? BeaconKind.request.value
                    : BeaconKind.post.value,
              },
        ],
      },
      'BeaconInvolvementsData' => {
        '__typename': 'query_root',
        'beaconInvolvements': [
          for (final id in (request.variables['ids'] as List).cast<String>())
            {
              '__typename': 'v2_BeaconInvolvement',
              'beaconId': id,
              'forwardedToIds': [_recipient],
              'helpOfferedIds': <String>[],
              'withdrawnIds': <String>[],
              'declinedOfferIds': <String>[],
              'rejectedIds': <String>[],
              'watchingIds': <String>[],
              'onwardForwarderIds': <String>[],
              'myForwardedRecipients': [
                {
                  '__typename': 'v2_MyForwardRecipient',
                  'edgeId': 'F$id',
                  'recipientId': _recipient,
                  'note': '',
                  'readAt': null,
                  'hasOnwardChild': false,
                  'recipientRejected': false,
                },
              ],
            },
        ],
      },
      _ => throw StateError('Unexpected operation: ${request.operationName}'),
    },
    selectResponse: (query, data) {
      final operation = parseString(
        query,
      ).definitions.whereType<OperationDefinitionNode>().single;
      final name = operation.name!.value;
      if (name != _authored && name != _involved) return data;
      final where = operation.selectionSet.selections
          .whereType<FieldNode>()
          .singleWhere((field) => field.name.value == 'beacon')
          .arguments
          .singleWhere((arg) => arg.name.value == 'where')
          .value;
      final requestsOnly = _hasRequestKind(where);
      requestPredicates[name] = requestsOnly;
      final rows = (data['beacon'] as List).cast<Map<String, Object?>>();
      // The fixture is a mixed collection at rest: mirror the server's
      // relevant WHERE predicate, not a pre-filtered Requests-only response.
      return {
        ...data,
        'beacon': requestsOnly
            ? rows
                  .where((row) => row['kind'] == BeaconKind.request.value)
                  .toList()
            : rows,
      };
    },
  ).timeout(_timeout);

  void expectRequestPredicate(String operation) {
    expect(
      sent.where((request) => request.operationName == operation),
      hasLength(1),
    );
    expect(
      requestPredicates[operation],
      isTrue,
      reason: '$operation must send kind: {_eq: 0} in beacon.where',
    );
  }
}

bool _hasRequestKind(ValueNode value) {
  if (value is! ObjectValueNode) return false;
  for (final field in value.fields) {
    final clause = field.value;
    if (field.name.value == '_and' &&
        clause is ListValueNode &&
        clause.values.any(_hasRequestKind)) {
      return true;
    }
    if (field.name.value == 'kind' &&
        clause is ObjectValueNode &&
        clause.fields.any((comparison) {
          final operand = comparison.value;
          return comparison.name.value == '_eq' &&
              operand is IntValueNode &&
              operand.value == '${BeaconKind.request.value}';
        })) {
      return true;
    }
  }
  return false;
}

class _RecipientProfiles extends Fake implements ProfileRepositoryPort {
  @override
  Future<List<Profile>> fetchProfilesByIds(Set<String> ids) async => [
    if (ids.contains(_recipient))
      const Profile(id: _recipient, displayName: 'Lena'),
  ];
}
