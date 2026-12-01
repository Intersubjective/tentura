import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/complaint/data/repository/complaint_repository.dart';
import 'package:tentura/features/complaint/domain/use_case/complaint_case.dart';
import 'package:tentura/features/complaint/ui/bloc/complaint_cubit.dart';
import 'package:tentura/features/complaint/ui/screen/complaint_screen.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/credentials/domain/use_case/credentials_case.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../credentials/credentials_case_test.dart'
    show FakeCredentialsRepository, TrackingAuthLocal;
import 'recording_complaint_case.dart'
    show FakeComplaintBeacons, FakeComplaintProfiles, RecordingComplaintCase;

const _entryId = 'PH0123456789ab';
const _entryName = 'Anna K.';
const _viewerId = 'Uviewer000001';
const _ownerId = 'Uowner0000001';
const _ownerShownName = 'Vadim K.';
const _owner = Profile(
  id: _ownerId,
  displayName: 'Vadim',
  contactName: _ownerShownName,
);
const _requestId = 'B0123456789ab';
const _requestTitle = 'Repair a bike';
const _details = 'This entry shares misleading information.';
final _now = DateTime.utc(2026, 12);

void main() {
  setUpAll(() async {
    // Measure the narrow Russian form with the font the app ships.
    final loader = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final bytes = File('fonts/Inter-$weight.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  });

  group('Reporting and hiding shared Field entries', () {
    test(
      'a shared person’s complaint names the entry and the person who added it',
      () async {
        await _withComplaints((complaints, sent) async {
          expect(await complaints.fetchReportedItem(_requestId), (
            title: _requestTitle,
            author: _ownerShownName,
          ));
          expect(await complaints.fetchReportedItem(_ownerId), (
            title: _ownerShownName,
            author: '',
          ));
          expect(await complaints.fetchReportedItem('X0123456789ab'), isNull);
          expect(sent, isEmpty);

          final item = await complaints.fetchReportedItem(_entryId);
          expect(item, (title: _entryName, author: _ownerShownName));
          expect(
            sent,
            isNotEmpty,
            reason: 'Read the viewer’s shared entry projection over GraphQL',
          );
        }, visible: true);
      },
    );

    testWidgets('the Russian complaint category fits on a narrow phone', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await _withComplaints((complaints, sent) async {
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        await _pumpComplaint(tester, _entryId, complaints, locale: locale);

        expect(find.text(_entryName), findsOneWidget);
        expect(find.text(_ownerShownName), findsOneWidget);
        expect(find.text(l10n.complaintTypeHint), findsOneWidget);
        expect(tester.takeException(), isNull);
      }, visible: true);
    });

    testWidgets(
      'an unavailable shared entry leaves the complaint form usable without a title',
      (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await _withComplaints((complaints, sent) async {
          const locale = Locale('ru');
          await _pumpComplaint(tester, _entryId, complaints, locale: locale);
          expect(find.text(_entryName), findsNothing);
          expect(find.text(_ownerShownName), findsNothing);
          expect(find.text(_entryId), findsNothing);

          final l10n = lookupL10n(locale);
          final category = find.byType(DropdownButton<ComplaintType>);
          await tester.tap(category);
          await _settle(tester);
          await tester.tap(find.text(l10n.violatesPlatformRules).last);
          await _settle(tester);
          await tester.enterText(
            find.widgetWithText(
              TextFormField,
              l10n.detailsRequired(kComplaintDetailsMinLength),
            ),
            _details,
          );
          final submit = find.widgetWithText(
            FilledButton,
            l10n.buttonSubmitComplaint,
          );
          await tester.ensureVisible(submit);
          await tester.tap(submit);
          await _settle(tester);
          expect(tester.takeException(), isNull);
          final submissions = sent.where(
            (request) => request.operationName == 'CreateComplaint',
          );
          expect(submissions, hasLength(1));
          expect(submissions.single.variables, {
            'id': _entryId,
            'type': ComplaintType.violatesPlatformRules.name,
            'email': '',
            'details': _details,
          });

          // Null alone would also pass if the use case skipped the lookup entirely.
          expect(await complaints.fetchReportedItem(_entryId), isNull);
          await tester.pump(Duration.zero); // Run Ferry's zero-delay cleanup.
          expect(
            sent.first.operationName,
            isNot('CreateComplaint'),
            reason:
                'Opening the form must look up the visibility-scoped target',
          );
        }, visible: false);
      },
    );

    testWidgets(
      'reporting a shared person selects the same Network rail as a registered person',
      (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final complaints = RecordingComplaintCase(profile: _owner).useCase;
        final rail = find.byType(HomeRailFrame);

        await _pumpComplaint(tester, _ownerId, complaints);
        expect(tester.widget<HomeRailFrame>(rail).selectedTab, HomeTab.network);
        final networkIndex = tester
            .widget<NavigationRail>(find.byType(NavigationRail))
            .selectedIndex;
        expect(networkIndex, isNotNull);

        await _pumpComplaint(tester, _entryId, complaints);
        expect(tester.widget<HomeRailFrame>(rail).selectedTab, HomeTab.network);
        expect(
          tester
              .widget<NavigationRail>(find.byType(NavigationRail))
              .selectedIndex,
          networkIndex,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}

Future<void> _withComplaints(
  Future<void> Function(ComplaintCase, List<WireSent>) exercise, {
  required bool visible,
}) async {
  final field = constellationFieldWire(
    now: _now,
    viewerId: _viewerId,
    phantoms: [],
    contacts: {_ownerId: _ownerShownName},
  );
  final projection = field['constellationField'] as Map<String, dynamic>;
  projection['foreignPhantoms'] = [
    if (visible)
      {
        '__typename': 'v2_ConstellationForeignPhantom',
        'id': _entryId,
        'displayName': _entryName,
        'attribution': {
          '__typename': 'v2_ConstellationPhantomAttribution',
          'visibleOwners': [
            {
              '__typename': 'v2_ConstellationPhantomVisibleOwner',
              'id': _ownerId,
              'displayName': _ownerShownName,
            },
          ],
          'otherOwnerCount': 0,
        },
      },
  ];

  final sent = <WireSent>[];
  await withRemoteWire(
    {'ConstellationFieldFetch': field},
    sent,
    (remote) => exercise(
      ComplaintCase(
        ComplaintRepository(
          remoteApiService: remote,
          log: Logger('Complaints'),
        ),
        CredentialsCase(FakeCredentialsRepository(), TrackingAuthLocal()),
        FakeComplaintBeacons(
          Beacon(
            id: _requestId,
            title: _requestTitle,
            author: _owner,
            createdAt: _now,
            updatedAt: _now,
          ),
        ),
        FakeComplaintProfiles(_owner),
        ConstellationRepository(remote),
      ),
      sent,
    ),
    errors: {'CreateComplaint': wireCodeError(1002)},
  );
}

Future<void> _pumpComplaint(
  WidgetTester tester,
  String id,
  ComplaintCase complaints, {
  Locale locale = const Locale('en'),
}) async {
  final cubit = ComplaintCubit(
    id: id,
    complaintCase: complaints,
    effects: FakeUiEffectPort(),
  );
  addTearDown(cubit.close);
  final router = RootStackRouter.build(routes: []);
  addTearDown(router.dispose);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: BlocProvider<ComplaintCubit>.value(
          value: cubit,
          child: RouterScope(
            controller: router,
            stateHash: 0,
            inheritableObserversBuilder: () => const [],
            child: StackRouterScope(
              controller: router,
              stateHash: 0,
              child: ComplaintScreen(key: ValueKey(id), id: id),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) => tester.pumpAndSettle(
  const Duration(milliseconds: 100),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 5),
);
