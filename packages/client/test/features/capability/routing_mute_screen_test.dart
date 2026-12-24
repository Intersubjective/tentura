import 'dart:async';

import 'package:ferry/ferry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_group.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/capability/data/gql/_g/my_routing_tags_fetch.data.gql.dart';
import 'package:tentura/features/capability/data/gql/_g/my_routing_tags_fetch.req.gql.dart';
import 'package:tentura/features/capability/data/repository/capability_repository.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

class _FakeAuthCubit extends Fake implements AuthCubit {
  @override
  AuthState get state =>
      AuthState(updatedAt: DateTime(2026), currentAccountId: 'U1');

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _FakeSettingsCubit extends Fake implements SettingsCubit {
  @override
  SettingsState get state =>
      const SettingsState(visibleVersion: 'test', introEnabled: false);

  @override
  Stream<SettingsState> get stream => const Stream.empty();

  @override
  Future<String?> tryGetCurrentAccountSeed() async => null;
}

class _FakeCapabilityRepository implements CapabilityRepositoryPort {
  _FakeCapabilityRepository({this.mutedSlugs = const []});

  List<String> mutedSlugs;
  String? lastMuteSlug;
  bool? lastMuteValue;
  int setMuteCalls = 0;

  @override
  Future<List<String>> fetchMyRoutingTags() async =>
      List<String>.from(mutedSlugs);

  @override
  Future<void> setRoutingMute({
    required String slug,
    required bool muted,
  }) async {
    setMuteCalls++;
    lastMuteSlug = slug;
    lastMuteValue = muted;
    if (muted) {
      if (!mutedSlugs.contains(slug)) {
        mutedSlugs = [...mutedSlugs, slug];
      }
    } else {
      mutedSlugs = mutedSlugs.where((s) => s != slug).toList();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RoutingTagsResponseClient implements RemoteRequestClient {
  int requests = 0;

  @override
  Stream<OperationResponse<TData, TVars>> request<TData, TVars>(
    OperationRequest<TData, TVars> request, [
    Stream<OperationResponse<TData, TVars>> Function(
      OperationRequest<TData, TVars>,
    )?
    forward,
  ]) {
    if (request is! GMyRoutingTagsReq) {
      throw UnsupportedError('Unexpected operation: ${request.operation}');
    }
    requests++;
    final data = GMyRoutingTagsData.fromJson({
      '__typename': 'query_root',
      'myRoutingTags': ['transport'],
    });
    return Stream.value(
      OperationResponse<TData, TVars>(
        operationRequest: request,
        dataSource: DataSource.Link,
        data: data as TData,
      ),
    );
  }
}

Future<_FakeCapabilityRepository> _pumpRoutingMuteScreen(
  WidgetTester tester, {
  List<String> mutedSlugs = const [],
  CapabilityRepositoryPort? repository,
  Size surfaceSize = const Size(900, 1200),
}) async {
  final getIt = GetIt.I;
  final authCubit = _FakeAuthCubit();
  final settingsCubit = _FakeSettingsCubit();
  final fakeRepository = _FakeCapabilityRepository(mutedSlugs: mutedSlugs);
  var registeredAuth = false;
  var registeredSettings = false;
  var registeredCapability = false;
  var registeredEffects = false;

  if (!getIt.isRegistered<AuthCubit>()) {
    getIt.registerSingleton<AuthCubit>(authCubit);
    registeredAuth = true;
  }
  if (!getIt.isRegistered<SettingsCubit>()) {
    getIt.registerSingleton<SettingsCubit>(settingsCubit);
    registeredSettings = true;
  }
  if (!getIt.isRegistered<CapabilityRepositoryPort>()) {
    getIt.registerSingleton<CapabilityRepositoryPort>(
      repository ?? fakeRepository,
    );
    registeredCapability = true;
  }
  if (!getIt.isRegistered<UiEffectPort>()) {
    getIt.registerSingleton<UiEffectPort>(FakeUiEffectPort());
    registeredEffects = true;
  }

  final router = RootRouter(
    Logger('test'),
    authCubit,
    settingsCubit,
    PostJoinNavigationCubit(),
  );
  addTearDown(() {
    router.dispose();
    if (registeredAuth && getIt.isRegistered<AuthCubit>()) {
      getIt.unregister<AuthCubit>();
    }
    if (registeredSettings && getIt.isRegistered<SettingsCubit>()) {
      getIt.unregister<SettingsCubit>();
    }
    if (registeredCapability &&
        getIt.isRegistered<CapabilityRepositoryPort>()) {
      getIt.unregister<CapabilityRepositoryPort>();
    }
    if (registeredEffects && getIt.isRegistered<UiEffectPort>()) {
      getIt.unregister<UiEffectPort>();
    }
  });

  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    MaterialApp.router(
      locale: const Locale('en'),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) =>
          TenturaResponsiveScope(child: child ?? const SizedBox.shrink()),
      routerConfig: router.config(
        deepLinkBuilder: (_) => DeepLink.path(kPathRoutingMute),
        includePrefixMatches: false,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fakeRepository;
}

Finder _chip(String slug) =>
    find.byKey(TestIds.key(TestIds.capabilityChip(slug)));

/// Expands every group accordion so all chips are in the tree.
Future<void> _expandAllGroups(WidgetTester tester, L10n l10n) async {
  for (final group in CapabilityGroup.values) {
    final header = find.text(_groupLabel(l10n, group));
    if (header.evaluate().isEmpty) continue;
    final tile = find.ancestor(
      of: header,
      matching: find.byType(ExpansionTile),
    );
    if (tile.evaluate().isEmpty) continue;
    if (tester.widget<ExpansionTile>(tile.first).initiallyExpanded) continue;
    await tester.tap(header);
  }
  await tester.pumpAndSettle();
}

String _groupLabel(L10n l10n, CapabilityGroup group) => switch (group) {
  CapabilityGroup.logistics => l10n.capabilityGroupLogistics,
  CapabilityGroup.communication => l10n.capabilityGroupCommunication,
  CapabilityGroup.knowledge => l10n.capabilityGroupKnowledge,
  CapabilityGroup.care => l10n.capabilityGroupCare,
  CapabilityGroup.resources => l10n.capabilityGroupResources,
  CapabilityGroup.technical => l10n.capabilityGroupTechnical,
  CapabilityGroup.rpg => l10n.capabilityGroupRpg,
  CapabilityGroup.special => l10n.capabilityGroupSpecial,
};

void main() {
  final l10n = lookupL10n(const Locale('en'));

  group('Routing mute capability sections', () {
    final logistics = CapabilityTag.values
        .where((tag) => tag.group == CapabilityGroup.logistics)
        .toList();
    final communicationTotal = CapabilityTag.values
        .where((tag) => tag.group == CapabilityGroup.communication)
        .length;
    final fullCount = '${logistics.length}/${logistics.length}';
    final mutedCount = '${logistics.length - 1}/${logistics.length}';
    final logisticsHeader = find.text(l10n.capabilityGroupLogistics);

    Finder tile(Finder header) =>
        find.ancestor(of: header, matching: find.byType(ExpansionTile));

    Finder count(Finder header, String value) =>
        find.descendant(of: tile(header), matching: find.text(value));

    // Both surfaces must render the extracted widget. Match the live tree so
    // these tests can execute before the public class and constructor exist.
    void expectSharedSection(Finder header) {
      expect(
        find.ancestor(
          of: header,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget.runtimeType.toString() == 'CapabilityGroupSection',
            description: 'CapabilityGroupSection',
          ),
        ),
        findsOneWidget,
      );
    }

    testWidgets('a saved mute opens only its group and shows enabled totals', (
      tester,
    ) async {
      final remote = _RoutingTagsResponseClient();
      final sync = TestRealtimeSyncPort();
      final repository = CapabilityRepository(remote, sync);
      addTearDown(sync.dispose);
      addTearDown(repository.dispose);
      await _pumpRoutingMuteScreen(tester, repository: repository);

      expect(remote.requests, 1);
      final communicationHeader = find.text(l10n.capabilityGroupCommunication);
      expect(
        tester.widget<ExpansionTile>(tile(logisticsHeader)).initiallyExpanded,
        isTrue,
      );
      expect(
        tester
            .widget<ExpansionTile>(tile(communicationHeader))
            .initiallyExpanded,
        isFalse,
      );
      expect(tester.widget<FilterChip>(_chip('transport')).selected, isFalse);
      expect(count(logisticsHeader, mutedCount), findsOneWidget);
      expect(
        count(communicationHeader, '$communicationTotal/$communicationTotal'),
        findsOneWidget,
      );
      expectSharedSection(logisticsHeader);
      expectSharedSection(communicationHeader);
    });

    testWidgets(
      'turning transport off and on saves each choice and updates the total',
      (
        tester,
      ) async {
        final repository = await _pumpRoutingMuteScreen(tester);
        expect(count(logisticsHeader, fullCount), findsOneWidget);
        await tester.tap(logisticsHeader);
        await tester.pumpAndSettle();
        final transport = _chip('transport');

        await tester.tap(transport);
        await tester.pumpAndSettle();
        expect(repository.setMuteCalls, 1);
        expect(repository.lastMuteSlug, 'transport');
        expect(repository.lastMuteValue, isTrue);
        expect(tester.widget<FilterChip>(transport).selected, isFalse);
        expect(count(logisticsHeader, mutedCount), findsOneWidget);

        await tester.tap(transport);
        await tester.pumpAndSettle();
        expect(repository.setMuteCalls, 2);
        expect(repository.lastMuteSlug, 'transport');
        expect(repository.lastMuteValue, isFalse);
        expect(tester.widget<FilterChip>(transport).selected, isTrue);
        expect(count(logisticsHeader, fullCount), findsOneWidget);
        expectSharedSection(transport);
      },
    );

    testWidgets('collapsed routing groups mount no chips until opened', (
      tester,
    ) async {
      await _pumpRoutingMuteScreen(tester);
      final chips = find.byType(FilterChip);
      expect(chips, findsNothing);
      expect(tester.allWidgets.whereType<FilterChip>(), isEmpty);

      await tester.tap(logisticsHeader);
      await tester.pumpAndSettle();

      expect(chips, findsNWidgets(logistics.length));
      for (final tag in logistics) {
        expect(_chip(tag.slug), findsOneWidget);
      }
      // Include offstage elements to catch chips that are mounted but hidden.
      expect(
        tester.allWidgets.whereType<FilterChip>().map((chip) => chip.key),
        unorderedEquals(
          logistics.map((tag) => TestIds.key(TestIds.capabilityChip(tag.slug))),
        ),
      );
      expectSharedSection(logisticsHeader);
    });

    testWidgets('a muted transport opens Logistics and stays unselected', (
      tester,
    ) async {
      await _pumpRoutingMuteScreen(tester, mutedSlugs: ['transport']);

      expect(
        tester.widget<ExpansionTile>(tile(logisticsHeader)).initiallyExpanded,
        isTrue,
      );
      final communicationHeader = find.text(l10n.capabilityGroupCommunication);
      expect(
        tester
            .widget<ExpansionTile>(tile(communicationHeader))
            .initiallyExpanded,
        isFalse,
      );
      expect(tester.widget<FilterChip>(_chip('transport')).selected, isFalse);

      await _expandAllGroups(tester, l10n);
      final chips = tester.widgetList<FilterChip>(find.byType(FilterChip));
      expect(
        chips.where((chip) => chip.selected).length,
        CapabilityTag.values.length - 1,
      );
      expectSharedSection(logisticsHeader);
    });
  });

  testWidgets(
    'renders all capability chips, selected with an empty muted set',
    (
      tester,
    ) async {
      await _pumpRoutingMuteScreen(tester);
      await _expandAllGroups(tester, l10n);

      expect(find.text(l10n.routingMuteScreenTitle), findsOneWidget);
      expect(find.text(l10n.routingMuteScreenDescription), findsOneWidget);
      expect(
        find.byType(FilterChip),
        findsNWidgets(CapabilityTag.values.length),
      );
      final chips = tester.widgetList<FilterChip>(find.byType(FilterChip));
      expect(chips.every((chip) => chip.selected), isTrue);
    },
  );

  testWidgets(
    'group header counter shows selected/total, not muted/total',
    (tester) async {
      await _pumpRoutingMuteScreen(tester, mutedSlugs: ['transport']);

      final logisticsTotal = CapabilityTag.values
          .where((t) => t.group == CapabilityGroup.logistics)
          .length;
      final expectedSelected = logisticsTotal - 1;

      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text(l10n.capabilityGroupLogistics),
            matching: find.byType(ExpansionTile),
          ),
          matching: find.text('$expectedSelected/$logisticsTotal'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('turning transport off persists a mute', (tester) async {
    final repo = await _pumpRoutingMuteScreen(tester);
    await _expandAllGroups(tester, l10n);

    await tester.tap(_chip('transport'));
    await tester.pumpAndSettle();

    expect(repo.setMuteCalls, 1);
    expect(repo.lastMuteSlug, 'transport');
    expect(repo.lastMuteValue, isTrue);
    expect(
      tester.widget<FilterChip>(_chip('transport')).selected,
      isFalse,
    );
  });

  for (final surface in const [
    Size(390, 844),
    Size(900, 1200),
  ]) {
    testWidgets(
      'description left edge matches block text at ${surface.width.toInt()}px (issue #139)',
      (tester) async {
        await _pumpRoutingMuteScreen(tester, surfaceSize: surface);

        final descDx = tester
            .getTopLeft(find.text(l10n.routingMuteScreenDescription))
            .dx;
        final groupDx = tester
            .getTopLeft(find.text(l10n.capabilityGroupLogistics))
            .dx;
        final tileDx = tester.getTopLeft(find.byType(ExpansionTile).first).dx;
        final tt = tester
            .element(find.text(l10n.routingMuteScreenDescription))
            .tt;
        final switchFinder = find.text(l10n.capabilityTagTransport);
        final switchDx = switchFinder.evaluate().isEmpty
            ? null
            : tester.getTopLeft(switchFinder).dx;

        expect(
          descDx,
          moreOrLessEquals(groupDx, epsilon: 1),
          reason:
              'w=${surface.width} desc=$descDx group=$groupDx switch=$switchDx '
              'tile=$tileDx screenH=${tt.screenHPadding}',
        );
        if (switchDx != null) {
          expect(
            descDx,
            moreOrLessEquals(switchDx, epsilon: 1),
            reason:
                'w=${surface.width} desc=$descDx group=$groupDx switch=$switchDx '
                'tile=$tileDx screenH=${tt.screenHPadding}',
          );
        }
      },
    );
  }
}
