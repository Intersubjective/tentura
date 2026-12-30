import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/forward/domain/use_case/person_forward_case.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/bloc/person_forward_cubit.dart';
import 'package:tentura/features/forward/ui/screen/forward_beacon_screen.dart';
import 'package:tentura/features/forward/ui/screen/person_forward_screen.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/mock_stack_router_scope.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/users_fetch_by_ids_wire.dart';
import '../auth/auth_test_helpers.dart';
import '../beacon_threads/support/room_body_harness.dart';
import '../block/support/controllable_block_case.dart';
import '../contacts/contacts_case_test.dart'
    show FakeContactsRepository, StreamingAuthLocal;
import 'support/forward_screen_wire_harness.dart';
import 'support/forward_transparency_harness.dart';

const _ru = Locale('ru');
const _requestTitle = 'Нужна лестница';

enum _Picker { request, person }

/// The original secure-storage read never returns, even when later reads work.
class _Account extends StreamingAuthLocal {
  _Account() : super(forwardViewer.id);

  bool stalled = false;
  int blockedReads = 0;

  @override
  Future<String> getCurrentAccountId() {
    if (!stalled) return super.getCurrentAccountId();
    blockedReads++;
    return Completer<String>().future;
  }
}

/// A contact sync was already writing its local cache when Forward opened.
class _Contacts extends FakeContactsRepository {
  final write = Completer<void>();
  bool writing = false;

  @override
  Future<void> replaceCache({
    required String accountId,
    required Map<String, String> names,
  }) async {
    writing = true;
    await write.future;
    await super.replaceCache(accountId: accountId, names: names);
  }
}

Future<ForwardScreenWire> _wire() async {
  final wire = ForwardScreenWire(
    people: [
      wireForwardPerson(forwardRecipient.id, forwardRecipient.displayName),
    ],
  )..authoredByViewer = true;
  Future<Map<String, dynamic>> row(String operation, String field) async {
    final data = await wire.respond((operationName: operation, variables: {}));
    return data[field] as Map<String, dynamic>;
  }

  final request = await row('BeaconFetchById', 'beacon_by_pk');
  final involvement = await row('BeaconInvolvementData', 'beaconInvolvement');
  wire.responses.addAll({
    'UsersFetchByIds': {
      '__typename': 'query_root',
      'user': [
        {
          ...wireUserRow(forwardRecipient.id),
          'display_name': forwardRecipient.displayName,
          'shares_active_context': true,
        },
      ],
    },
    'BeaconsForwardableByViewer': {
      '__typename': 'query_root',
      'beacon': <Map<String, dynamic>>[],
    },
    'BeaconsFetchByUserId': {
      '__typename': 'query_root',
      'beacon': [
        {...request, 'title': _requestTitle},
      ],
    },
    'BeaconInvolvementsData': {
      '__typename': 'query_root',
      'beaconInvolvements': [
        {...involvement, 'beaconId': forwardRequestId},
      ],
    },
  });
  return wire;
}

Future<void> _withPicker(
  WidgetTester tester,
  _Picker picker, {
  required _Account account,
  required _Contacts cache,
  required Future<void> Function() check,
}) async {
  await usePhoneSurface(tester);
  registerFakeAppNavigator();
  registerForwardTransparencyDependencies();
  final store = ContactNameStore();
  GetIt.I.registerSingleton<ContactNameStore>(store);
  final sync = buildTestRealtimeSync();
  final logger = Logger('Forward recovery');
  final contacts = ContactsCase(
    cache,
    buildTestAuthCase(account, EmptyAuthRemote()),
    store,
    sync.case_,
    env: const Env(),
    logger: logger,
  );
  addTearDown(() async {
    await contacts.dispose();
    await sync.port.dispose();
    await account.dispose();
    await GetIt.I.unregister<ContactNameStore>();
    await store.dispose();
  });
  await tester.pump();
  final wire = await _wire();
  await withRemoteWire(
    const {},
    wire.sent,
    (remote) async {
      final beacons = BeaconRepository(remote, sync.port);
      final forwards = ForwardRepository(remote, beacons, sync.port);
      final profiles = ProfileRepository(remote);
      addTearDown(beacons.dispose);
      addTearDown(forwards.dispose);
      addTearDown(profiles.dispose);
      final page = switch (picker) {
        _Picker.request => BlocProvider(
          create: (_) => ForwardCubit(
            beaconId: forwardRequestId,
            checkForwardPermission: true,
            forwardCase: ForwardCase(
              forwards,
              account,
              BeaconFactCardRepository(remote),
              profiles,
              contacts,
              noopBlockCase(),
            ),
          ),
          child: const ForwardBeaconScreen(beaconId: forwardRequestId),
        ),
        _Picker.person => BlocProvider(
          create: (_) => PersonForwardCubit(
            personId: forwardRecipient.id,
            personForwardCase: PersonForwardCase(
              forwards,
              beacons,
              profiles,
              account,
              contacts,
              env: const Env(),
              logger: logger,
            ),
          ),
          child: PersonForwardScreen(personId: forwardRecipient.id),
        ),
      };
      await tester.pumpPeopleTagsWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ProfileCubit>.value(
              value: RoomBodyHarnessProfileCubit(forwardViewer),
            ),
            BlocProvider(create: (_) => ScreenCubit(GetIt.I<UiEffectPort>())),
          ],
          child: MaterialApp(
            locale: _ru,
            supportedLocales: L10n.supportedLocales,
            localizationsDelegates: L10n.localizationsDelegates,
            theme: TenturaTheme.light(),
            builder: (_, child) => TenturaResponsiveScope(child: child!),
            home: wrapWithMockStackRouter(page),
          ),
        ),
      );
      await tester.pump();
      await check();
    },
    responseFor: wire.respond,
    deferClose: addTearDown,
  );
}

final _spinner = find.byType(TenturaCircularProgress);
final _l10n = lookupL10n(_ru);
final _retry = find.text(_l10n.myWorkRetry);
final _error = find.textContaining(
  RegExp(
    [
      _l10n.screenLoadErrorNetworkTitle,
      _l10n.screenLoadErrorUnknownTitle,
      _l10n.profileUnavailableTitle,
    ].map(RegExp.escape).join('|'),
  ),
);

// A generous outer bound, not a requirement for a particular timer value.
// Pump fake time only: never await the blocked future or settle a spinner.
Future<void> _advance(WidgetTester tester) async {
  for (var second = 0; second < 60; second++) {
    await tester.pump(const Duration(seconds: 1));
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  expect(tester.takeException(), isNull);
  expect(
    _spinner,
    findsNothing,
    reason: 'Forward is still loading after a minute',
  );
}

Future<void> _retryLoad(WidgetTester tester) async {
  expect(_error, findsOneWidget);
  expect(_retry, findsOneWidget);
  for (final text in [_error, _retry]) {
    expect(
      tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
      isFalse,
    );
  }
  await tester.ensureVisible(_retry);
  await tester.pump();
  expect(_retry.hitTestable(), findsOneWidget);
  await tester.tap(_retry);
  await tester.pump();
  await _advance(tester);
}

void main() {
  for (final picker in _Picker.values) {
    final result = find.text(
      picker == _Picker.request ? forwardRecipient.displayName : _requestTitle,
    );
    final screen = picker == _Picker.request
        ? 'Request Forward'
        : 'Person Forward';
    group('$screen at 375×667 in Russian', () {
      testWidgets(
        'a stalled account read shows an error and Retry loads the list without reopening',
        (tester) async {
          final account = _Account()..stalled = true;
          await _withPicker(
            tester,
            picker,
            account: account,
            cache: _Contacts()..write.complete(),
            check: () async {
              expect(account.blockedReads, isPositive);
              await _advance(tester);
              expect(result, findsNothing);
              // A retry can itself stall. It must leave the same way out.
              final reads = account.blockedReads;
              await _retryLoad(tester);
              expect(account.blockedReads, greaterThan(reads));
              expect(result, findsNothing);
              account.stalled = false;
              await _retryLoad(tester);
              expect(result, findsOneWidget);
              expect(_retry, findsNothing);
              expect(_error, findsNothing);
            },
          );
        },
      );

      testWidgets('a pending contact cache write cannot strand the picker', (
        tester,
      ) async {
        final cache = _Contacts()..fetchMineResult = {'Uother0000001': 'Лена'};
        await _withPicker(
          tester,
          picker,
          account: _Account(),
          cache: cache,
          check: () async {
            expect(cache.writing, isTrue);
            await _advance(tester);
            // Names are optional: loading the actual list with cached names is
            // also recovery. Otherwise the user must be able to retry in place.
            if (result.evaluate().isEmpty) {
              cache.write.complete();
              await _retryLoad(tester);
            }
            expect(result, findsOneWidget);
            expect(_retry, findsNothing);
            expect(_error, findsNothing);
          },
        );
      });
    });
  }
}
