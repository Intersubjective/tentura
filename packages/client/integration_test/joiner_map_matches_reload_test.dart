import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/screen/joiner_review_screen.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:web/web.dart' as web;

import 'support/browser_graphql_transport_probe.dart';
import 'support/e2e_test_helpers.dart';

const _inspection = 'mapMatchInspection';
const _snapshot = 'mapMatchSnapshot';

enum _Flow { reload, back, answer }

// Keep the driver alive while the same signed-in Profile document reloads.
Future<void> main() async {
  if (Uri.base.queryParameters.containsKey(_inspection)) {
    try {
      final result = await _inspectProfile().timeout(
        const Duration(seconds: 45),
      );
      web.window.setProperty(_snapshot.toJS, jsonEncode(result).toJS);
    } on Object catch (error, stack) {
      web.window.setProperty(
        _snapshot.toJS,
        jsonEncode({'error': '$error\n$stack'}).toJS,
      );
    }
    return;
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final flow in _Flow.values) {
    testWidgets(
      switch (flow) {
        _Flow.reload =>
          'Profile reopens both accepted map matches after a browser reload',
        _Flow.back =>
          'Browser Back closes the review and Profile reopens both matches',
        _Flow.answer =>
          'After reload each proposal can be answered and invite matches remain accessible',
      },
      (tester) async {
        await launchApp(app.main);
        await logout(tester);
        final run = uniqueRunId('map-matches');
        final people = GetIt.I<PhantomRepositoryPort>();
        final invites = <String, String>{};
        for (final name in ['ivan', 'olga']) {
          await loginAs(tester, '$run-$name@test.tentura.local');
          final id = await people.create(name: 'Ada');
          invites[GetIt.I<AuthCubit>().state.currentAccountId] = await people
              .inviteEnsure(id: id);
          await logout(tester);
        }
        expect(invites, hasLength(2));
        final joiner = '$run-ada@test.tentura.local';
        if (flow == _Flow.answer) {
          // Accepted invites have owner IDs only. Seed actual unanswered
          // proposals, whose LP IDs are the only legal answer targets.
          for (final name in ['vera', 'lena']) {
            final pair = await bootstrapFixture(
              runId: '$run-$name',
              authorEmail: '$name-$run@test.tentura.local',
              helperEmail: joiner,
            );
            await loginAs(tester, pair.authorEmail);
            final id = await people.create(name: 'Ada');
            await people.link(phantomId: id, userId: pair.helperUserId);
            await logout(tester);
          }
        }
        await loginAs(tester, joiner);
        final viewer = GetIt.I<AuthCubit>().state.currentAccountId;
        await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceRu);
        for (final code in invites.values) {
          await GetIt.I<InvitationRepository>().acceptExistingInvite(code);
        }
        // Invite acceptance enqueues the merge. Wait for the worker rather
        // than mistaking a one-owner snapshot for a client regression.
        var review = await people.fetchJoinerReview();
        final deadline = DateTime.now().add(const Duration(seconds: 30));
        while (review.owners.length < 2 && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 400));
          review = await people.fetchJoinerReview().timeout(
            const Duration(seconds: 5),
          );
        }
        expect(
          review.owners.map((owner) => owner.id),
          unorderedEquals(invites.keys),
        );
        expect(
          review.pendingProposals,
          hasLength(flow == _Flow.answer ? 2 : 0),
        );

        final frame = web.HTMLIFrameElement()
          ..style.cssText =
              'position:fixed;top:0;left:0;border:0;width:375px;height:667px'
          ..src = Uri.base
              .replace(
                queryParameters: {_inspection: flow.name},
                fragment: kPathProfile,
              )
              .toString();
        web.document.body!.appendChild(frame);
        addTearDown(() {
          web.document.body!.removeChild(frame);
        });
        Future<Map<String, dynamic>> read(String phase) async {
          final deadline = DateTime.now().add(const Duration(seconds: 75));
          while (DateTime.now().isBefore(deadline)) {
            final raw = frame.contentWindow!.getProperty<JSString?>(
              _snapshot.toJS,
            );
            if (raw != null) {
              final data = jsonDecode(raw.toDart) as Map<String, dynamic>;
              if (data['error'] case final String error) fail(error);
              if (data['phase'] == phase) return data;
            }
            await tester.pump(const Duration(milliseconds: 150));
          }
          fail('Profile did not report $phase');
        }

        final initial = await read('initial');
        expect(initial['viewer'], viewer);
        expect(initial['owners'], unorderedEquals(invites.keys));
        if (flow != _Flow.back) frame.contentWindow!.location.reload();
        final after = flow == _Flow.back ? initial : await read('reload');
        if (flow == _Flow.back) {
          expect(
            after['traversed'],
            isTrue,
            reason: 'A real popstate must occur',
          );
          expect(
            after['closed'],
            isTrue,
            reason: 'Browser Back must dismiss the review to Profile',
          );
        }
        expect(after['viewer'], viewer);
        expect(after['owners'], unorderedEquals(invites.keys));
        expect(after['locale'], 'ru');
        expect(
          after['entry'],
          isTrue,
          reason: 'Profile must keep unanswered matches after ${flow.name}',
        );
        expect(
          after['shown'],
          unorderedEquals(review.owners.map((owner) => owner.title)),
        );
        expect(after['remove'], isTrue);
        if (flow == _Flow.answer) {
          expect(after['answerable'], [
            for (final proposal in review.pendingProposals) proposal.ownerTitle,
          ]);
          expect(after['answers'], [
            for (final i in [0, 1])
              {'id': review.pendingProposals[i].id, 'confirm': i == 1},
          ]);
          expect(after['remaining'], isEmpty);
          expect(
            after['ownersAccessible'],
            isTrue,
            reason: 'Answering proposals must not hide separate invite owners',
          );
        }
      },
    );
  }
}

Future<Map<String, Object?>> _inspectProfile() async {
  final navigation =
      web.window.performance.getEntriesByType('navigation').toDart.single
          as web.PerformanceNavigationTiming;
  final reload = navigation.type == 'reload';
  final flow = _Flow.values.byName(Uri.base.queryParameters[_inspection]!);
  if (flow == _Flow.back) {
    // Give the embedded tab its own prior Profile history entry. Otherwise
    // Back can navigate the driver itself away from the test document.
    web.window.history.pushState(null, '', web.window.location.href);
  }
  final probe = BrowserGraphqlTransportProbe()..install();
  await app.main();
  final live = LiveWidgetController(WidgetsBinding.instance);
  final profile = find.byType(ProfileScreen);
  final screen = find.byType(JoinerReviewScreen);
  Future<void> waitFor(bool Function() ready) async {
    final deadline = DateTime.now().add(const Duration(seconds: 25));
    while (!ready()) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError(
          'Not ready at ${Uri.base}: profile=${profile.evaluate().length}, '
          'review=${screen.evaluate().length}, operations=${probe.entries.map((e) => e['operation']).toSet()}',
        );
      }
      await live.pump(const Duration(milliseconds: 100));
    }
  }

  Map<String, dynamic>? response(String op) =>
      probe.entries
              .where(
                (e) =>
                    e['operation'] == op &&
                    e['completed'] == true &&
                    e['failed'] == false,
              )
              .lastOrNull?['response']
          as Map<String, dynamic>?;
  await waitFor(() => response('JoinerReview') != null);
  final review =
      (response('JoinerReview')!['data'] as Map)['joinerReview'] as Map;
  final owners = (review['owners'] as List).cast<Map<String, dynamic>>();
  await waitFor(() => (reload ? profile : screen).evaluate().isNotEmpty);
  await live.pump(const Duration(milliseconds: 600));
  final context = (reload ? profile : screen).evaluate().single;
  final l10n = L10n.of(context)!;
  final entry = find.text(l10n.joinerReviewOpen);
  final result = <String, Object?>{
    'phase': reload ? 'reload' : 'initial',
    'viewer': GetIt.I<AuthCubit>().state.currentAccountId,
    'owners': [for (final owner in owners) owner['id']],
    'locale': Localizations.localeOf(context).languageCode,
    'entry': entry.evaluate().isNotEmpty,
  };
  Future<void> tap(Finder label) async {
    await live.ensureVisible(label);
    await live.pump(const Duration(milliseconds: 300));
    await live.tap(label.hitTestable());
  }

  if (flow == _Flow.back) {
    var traversed = false;
    final listener = web.window.onPopState.listen((_) => traversed = true);
    try {
      web.window.history.back();
      await waitFor(() => traversed);
      await live.pump(const Duration(seconds: 1));
      result['traversed'] = traversed;
      result['closed'] =
          screen.evaluate().isEmpty && profile.evaluate().isNotEmpty;
      result['entry'] = entry.evaluate().isNotEmpty;
    } finally {
      await listener.cancel();
    }
  } else if (!reload) {
    await tap(find.text(l10n.joinerReviewContinue));
    await waitFor(
      () =>
          response('JoinerReviewAcknowledge') != null &&
          profile.evaluate().isNotEmpty,
    );
    return result;
  }
  if (result['entry'] == true) {
    await tap(entry);
    await waitFor(() => screen.evaluate().isNotEmpty);
    await live.pump(const Duration(milliseconds: 500));
    result['shown'] = [
      for (final owner in owners)
        if (find
            .text(owner['title'] as String)
            .hitTestable()
            .evaluate()
            .isNotEmpty)
          owner['title'],
    ];
    final remove = find.text(l10n.joinerReviewRemove);
    await live.ensureVisible(remove);
    await live.pump(const Duration(milliseconds: 300));
    result['remove'] = remove.hitTestable().evaluate().isNotEmpty;
    if (flow == _Flow.answer) {
      final proposals = (review['pendingProposals'] as List)
          .cast<Map<String, dynamic>>();
      final answerable = <String>[];
      for (final i in [0, 1]) {
        // QA bootstrap can give both authors the same display name. Scope
        // each visible answer to its own proposal, not to that shared name.
        final card = find.byKey(ValueKey(proposals[i]['id'] as String));
        final title = proposals[i]['ownerTitle'] as String;
        if (find
                .descendant(of: card, matching: find.text(title))
                .evaluate()
                .length ==
            1) {
          answerable.add(title);
        }
        await tap(
          find.descendant(
            of: card,
            matching: find.text(
              i == 1 ? l10n.joinerReviewConfirm : l10n.joinerReviewReject,
            ),
          ),
        );
        await waitFor(() => card.evaluate().isEmpty);
        await live.pump(const Duration(milliseconds: 300));
      }
      result['answerable'] = answerable;
      result['answers'] = [
        for (final entry in probe.entries)
          if (entry['operation'] == 'PhantomLinkProposalAnswer' &&
              entry['completed'] == true &&
              entry['failed'] == false)
            entry['variables'],
      ];
      result['remaining'] = find
          .text(l10n.joinerReviewQuestion)
          .evaluate()
          .map((e) => e.toString())
          .toList();
      await tap(find.text(l10n.joinerReviewContinue));
      await waitFor(() => profile.evaluate().isNotEmpty);
      await live.pump(const Duration(milliseconds: 600));
      result['ownersAccessible'] = entry.evaluate().isNotEmpty;
    }
  }
  return result;
}
