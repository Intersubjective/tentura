import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/invitation/domain/entity/invite_preview.dart';
import 'package:tentura/features/invitation/domain/port/invitation_accept_port.dart';
import 'package:tentura/features/invitation/domain/exception.dart';
import 'package:tentura/features/invitation/ui/bloc/accept_invite_cubit.dart';
import 'package:tentura/features/invitation/ui/message/accept_invite_messages.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/effect/ui_effect.dart';

import '../../support/recording_post_join_navigation_cubit.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

void main() {
  group('AcceptInviteCubit', () {
    late FakeInvitationAcceptPort repo;
    late FakeUiEffectPort effects;
    late RecordingPostJoinNavigationCubit postJoin;
    late AcceptInviteCubit cubit;

    setUp(() {
      repo = FakeInvitationAcceptPort();
      effects = FakeUiEffectPort();
      postJoin = RecordingPostJoinNavigationCubit();
      cubit = AcceptInviteCubit.withPort(
        repo,
        effects: effects,
        postJoinNavigation: postJoin,
      );
    });

    tearDown(() => cubit.close());

    group('Request invite admission', () {
      test(
        'routes according to the admission response after confirmation',
        () async {
          await _expectRequestAdmission(
            result: ExistingInviteAcceptance.requestLapsed,
            destinations: [],
            route: NavigateReplaceTarget.home,
          );
          await _expectRequestAdmission(
            result: ExistingInviteAcceptance.accepted,
            destinations: ['B1'],
            route: NavigateReplaceTarget.homeInboxTab,
          );
        },
      );

      test('a closed preview cannot be accepted', () async {
        repo.previewResult = _requestPreview(lapsed: true);

        await cubit.start('I806d29daebbe');
        expect(cubit.state.needsConfirmation, isTrue);
        expect(cubit.state.pendingBeacon?.lapsed, isTrue);

        await cubit.confirmAccept();
        expect(repo.acceptCalls, 0);
        expect(cubit.state.pendingInvite, isNull);
        expect(postJoin.inviteBeaconIds, isEmpty);
        expect(
          effects.emitted.whereType<NavigateReplace>().map((e) => e.target),
          [NavigateReplaceTarget.home],
        );
      });

      test(
        'keeps confirmation dismissed when a preview arrives after admission',
        () async {
          const code = 'I806d29daebbe';
          repo.previewResult = _requestPreview(lapsed: false);
          await cubit.start(code);
          expect(cubit.state.needsConfirmation, isTrue);
          expect(cubit.state.pendingBeacon?.id, 'B1');

          final admission = Completer<ExistingInviteAcceptance>();
          repo.admissionInFlight = admission;
          final confirmation = cubit.confirmAccept();
          expect(repo.acceptCalls, 1);

          final preview = Completer<InvitePreview>();
          repo.previewInFlight = preview.future;
          final loading = cubit.start(code);
          expect(repo.previewCalls, 2);

          admission.complete(ExistingInviteAcceptance.accepted);
          await confirmation;
          expect(cubit.state.pendingInvite, isNull);
          expect(cubit.state.needsConfirmation, isFalse);
          expect(postJoin.inviteBeaconIds, ['B1']);
          expect(
            effects.emitted.whereType<NavigateReplace>().map((e) => e.target),
            [NavigateReplaceTarget.homeInboxTab],
          );

          final effectsBeforePreview = effects.emitted.toList();
          final stateAfterAdmission = cubit.state;
          final lateStates = <AcceptInviteState>[];
          final subscription = cubit.stream.listen(lateStates.add);
          addTearDown(subscription.cancel);
          preview.complete(_requestPreview(lapsed: true));
          await loading;
          await Future<void>.delayed(Duration.zero);

          expect(effects.emitted, effectsBeforePreview);
          expect(postJoin.inviteBeaconIds, ['B1']);
          expect(lateStates, isEmpty);
          expect(cubit.state, stateAfterAdmission);
          expect(cubit.state.pendingInvite, isNull);
          expect(cubit.state.needsConfirmation, isFalse);
        },
      );
    });

    test('trailing dash on invalid code prefers dash hint', () async {
      await cubit.start('IQAFX0000000-');
      expect(repo.previewCalls, 0);
      expect(
        effects.emitted.whereType<ShowMessage>().map((e) => e.message),
        contains(isA<InviteTrailingDashHintMessage>()),
      );
    });

    test('invalid code emits messaging without preview call', () async {
      await cubit.start('bad');
      expect(repo.previewCalls, 0);
      expect(cubit.state.status, isA<StateIsSuccess>());
      expect(
        effects.emitted.whereType<ShowMessage>().map((e) => e.message),
        contains(isA<InviteInvalidCodeMessage>()),
      );
      expect(
        effects.emitted.whereType<NavigateReplace>(),
        isNotEmpty,
      );
    });

    test('trailing dash normalizes before preview', () async {
      repo.previewResult = const InvitePreview(
        codeStatus: InviteCodeStatus.available,
        callerStatus: InviteCallerStatus.anonymous,
      );
      await cubit.start('I806d29daebbe-');
      expect(repo.previewCalls, 1);
      expect(cubit.state.code, 'I806d29daebbe');
      expect(cubit.state.pendingSignupCode, 'I806d29daebbe');
    });

    test('already-friends short-circuits without accept POST', () async {
      repo.previewResult = const InvitePreview(
        codeStatus: InviteCodeStatus.available,
        callerStatus: InviteCallerStatus.alreadyFriends,
      );
      await cubit.start('Iabc123');
      expect(repo.acceptCalls, 0);
      expect(cubit.state.status, isA<StateIsSuccess>());
      expect(
        effects.emitted.whereType<ShowMessage>().map((e) => e.message),
        contains(isA<InviteAlreadyFriendsMessage>()),
      );
    });

    // #272: opening your own invite link while signed in says plainly that
    // it is yours, how to use it, and offers to copy the link.
    test('own invite link explains itself and offers Copy link', () async {
      repo.previewResult = const InvitePreview(
        codeStatus: InviteCodeStatus.available,
        callerStatus: InviteCallerStatus.isInviter,
      );
      await cubit.start('Iabc123');
      expect(repo.acceptCalls, 0);
      final message = effects.emitted
          .whereType<ShowMessage>()
          .map((e) => e.message)
          .whereType<InviteOwnInviteLinkMessage>()
          .single;
      expect(message.code, 'Iabc123');
      expect(message.toEn, contains('your own invite link'));
      expect(message.toEn, contains('private browser window'));
      expect(message.toRu, contains('приватном окне'));
      expect(message.label.toEn, 'Copy link');
      expect(message.label.toRu, 'Копировать ссылку');
      expect(effects.emitted.whereType<NavigateReplace>(), isNotEmpty);
    });

    test('existing-user awaits confirmation', () async {
      repo.previewResult = const InvitePreview(
        codeStatus: InviteCodeStatus.available,
        callerStatus: InviteCallerStatus.existingUser,
        inviter: InvitePreviewInviter(id: 'U1', displayName: 'Alice'),
        beacon: InvitePreviewBeacon(id: 'B1', title: 'Help needed'),
      );
      await cubit.start('Iabc123');
      expect(cubit.state.needsConfirmation, isTrue);
      expect(
        cubit.state.pendingInviter,
        const Profile(id: 'U1', displayName: 'Alice'),
      );
      expect(cubit.state.pendingBeacon?.id, 'B1');
    });

    test(
      'existing-user confirmation carries the inviter photo (#388)',
      () async {
        repo.previewResult = InvitePreview(
          codeStatus: InviteCodeStatus.available,
          callerStatus: InviteCallerStatus.existingUser,
          inviter: InvitePreviewInviter.fromJson({
            'id': 'U1',
            'displayName': 'Alice',
            'image': '$kImageServer/$kImagesPath/U1/img42.$kImageExt',
          }),
        );
        await cubit.start('Iabc123');
        final inviter = cubit.state.pendingInviter!;
        expect(inviter.hasAvatar, isTrue);
        expect(
          inviter.avatarUrl,
          '$kImageServer/$kImagesPath/U1/img42.$kImageExt',
        );
      },
    );

    test('confirmAccept with beacon navigates to inbox tab', () async {
      repo.previewResult = const InvitePreview(
        codeStatus: InviteCodeStatus.available,
        callerStatus: InviteCallerStatus.existingUser,
        inviter: InvitePreviewInviter(id: 'U1', displayName: 'Alice'),
        beacon: InvitePreviewBeacon(id: 'B1', title: 'Help needed'),
      );
      await cubit.start('Iabc123');
      effects.clear();
      await cubit.confirmAccept();
      expect(repo.acceptCalls, 1);
      expect(effects.emitted.whereType<ShowMessage>(), isEmpty);
      expect(
        effects.emitted.whereType<NavigateReplace>().map((e) => e.target),
        contains(NavigateReplaceTarget.homeInboxTab),
      );
      final dest = postJoin.takeDestination();
      expect(dest?.beaconId, 'B1');
      expect(dest?.showSnackbar, isTrue);
    });

    // #501: a Post invite keeps saying "post" after accepting.
    test('a Post invite carries its kind to the post-join message', () async {
      repo.previewResult = InvitePreview(
        codeStatus: InviteCodeStatus.available,
        callerStatus: InviteCallerStatus.existingUser,
        inviter: const InvitePreviewInviter(id: 'U1', displayName: 'Alice'),
        beacon: InvitePreviewBeacon.fromJson(const {
          'id': 'P1',
          'title': '',
          'kind': 'post',
        }),
      );
      await cubit.start('Iabc123');
      await cubit.confirmAccept();
      final dest = postJoin.takeDestination();
      expect(dest?.beaconId, 'P1');
      expect(dest?.isPost, isTrue);

      final message = BeaconInviteAcceptedMessage(
        inviterName: 'Alice',
        beaconId: 'P1',
        beaconTitle: '',
        isPost: dest!.isPost,
      );
      expect(message.toEn, 'Alice shared a post with you.');
      expect(message.toRu, 'Alice поделился(ась) с вами постом.');
      expect(message.label.toEn, 'Open post');
      expect(
        InvitePreviewBeacon.fromJson(const {'id': 'B1', 'title': 'x'}).isPost,
        isFalse,
      );
    });

    test('confirmAccept posts accept-as-existing', () async {
      repo.previewResult = const InvitePreview(
        codeStatus: InviteCodeStatus.available,
        callerStatus: InviteCallerStatus.existingUser,
        inviter: InvitePreviewInviter(id: 'U1', displayName: 'Alice'),
      );
      await cubit.start('Iabc123');
      effects.clear();
      await cubit.confirmAccept();
      expect(repo.acceptCalls, 1);
      expect(cubit.state.status, isA<StateIsSuccess>());
      expect(
        effects.emitted.whereType<ShowMessage>().map((e) => e.message),
        contains(isA<InviteAcceptedMessage>()),
      );
    });

    test('404 after confirm is non-fatal messaging', () async {
      repo.previewResult = const InvitePreview(
        codeStatus: InviteCodeStatus.available,
        callerStatus: InviteCallerStatus.existingUser,
        inviter: InvitePreviewInviter(id: 'U1', displayName: 'Alice'),
      );
      repo.acceptError = const InvitationNoLongerValid();
      await cubit.start('Iabc123');
      effects.clear();
      await cubit.confirmAccept();
      expect(cubit.state.status, isA<StateIsSuccess>());
      expect(
        effects.emitted.whereType<ShowMessage>().map((e) => e.message),
        contains(isA<InviteNotFoundMessage>()),
      );
    });

    test('anonymous preview navigates to signup path', () async {
      repo.previewResult = const InvitePreview(
        codeStatus: InviteCodeStatus.available,
        callerStatus: InviteCallerStatus.anonymous,
      );
      await cubit.start('Iabc123');
      expect(cubit.state.pendingSignupCode, 'Iabc123');
    });
  });
}

InvitePreview _requestPreview({required bool lapsed}) => InvitePreview(
  codeStatus: InviteCodeStatus.available,
  callerStatus: InviteCallerStatus.existingUser,
  inviter: const InvitePreviewInviter(id: 'U1', displayName: 'Alice'),
  beacon: InvitePreviewBeacon(id: 'B1', title: 'T', lapsed: lapsed),
);

Future<void> _expectRequestAdmission({
  required ExistingInviteAcceptance result,
  required List<String> destinations,
  required NavigateReplaceTarget route,
}) async {
  final repo = FakeInvitationAcceptPort()
    ..previewResult = _requestPreview(lapsed: false)
    ..acceptResult = result;
  final effects = FakeUiEffectPort();
  final postJoin = RecordingPostJoinNavigationCubit();
  final cubit = AcceptInviteCubit.withPort(
    repo,
    effects: effects,
    postJoinNavigation: postJoin,
  );
  addTearDown(cubit.close);

  await cubit.start('I806d29daebbe');
  expect(cubit.state.needsConfirmation, isTrue);
  expect(cubit.state.pendingBeacon?.lapsed, isFalse);
  await cubit.confirmAccept();

  expect(repo.acceptCalls, 1);
  expect(cubit.state.pendingInvite, isNull);
  expect(cubit.state.needsConfirmation, isFalse);
  if (result == ExistingInviteAcceptance.requestLapsed) {
    expect(
      effects.emitted.whereType<ShowMessage>().map((effect) => effect.message),
      isNot(
        contains(
          anyOf(
            isA<InviteAcceptedMessage>(),
            isA<BeaconInviteAcceptedMessage>(),
            isA<InviteMapConfirmationMessage>(),
          ),
        ),
      ),
    );
  }
  expect(
    {
      'requests': postJoin.inviteBeaconIds,
      'routes': effects.emitted.whereType<NavigateReplace>().map(
        (e) => e.target,
      ),
    },
    {
      'requests': destinations,
      'routes': [route],
    },
    reason: 'Admission was $result.',
  );
}

class FakeInvitationAcceptPort implements InvitationAcceptPort {
  FakeInvitationAcceptPort();

  InvitePreview? previewResult;
  Future<InvitePreview>? previewInFlight;
  Completer<ExistingInviteAcceptance>? admissionInFlight;
  ExistingInviteAcceptance acceptResult = ExistingInviteAcceptance.accepted;
  InvitationException? acceptError;
  int previewCalls = 0;
  int acceptCalls = 0;

  @override
  Future<InvitePreview> fetchInvitePreview(String code) async {
    previewCalls++;
    if (previewInFlight case final pending?) return pending;
    return previewResult ??
        const InvitePreview(
          codeStatus: InviteCodeStatus.invalid,
          callerStatus: InviteCallerStatus.anonymous,
        );
  }

  @override
  Future<ExistingInviteAcceptance> acceptExistingInvite(String code) async {
    acceptCalls++;
    if (acceptError != null) {
      throw acceptError!;
    }
    if (admissionInFlight case final pending?) return pending.future;
    return acceptResult;
  }
}
