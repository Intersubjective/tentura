import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../forward/support/recipient_phone_layout_checks.dart';
import 'copy_existing_action_test_support.dart';

class _EditorPeopleWire extends CopyEditorWire {
  final recipients = recipientPhoneWire();

  @override
  Map<String, dynamic> beacon(String id) => {
    ...super.beacon(id),
    if (id == savedRequestId || id == savedPostId)
      'description': 'Помогите перевезти пианино.',
    if (id == savedRequestId) 'title': 'Перевезти пианино',
  };

  @override
  Future<Map<String, dynamic>> respond(WireSent call) =>
      switch (call.operationName) {
        'ForwardCandidatesFetch' ||
        'PersonTags' ||
        'PersonTagMemberships' ||
        'PersonAutoTags' => recipients.respond(call),
        _ => super.respond(call),
      };
}

void main() {
  setUpAll(loadBundledBodyFont);
  for (final size in [
    kNarrowPhoneSurface,
    kPhoneSurface,
    const Size(667, 375),
  ]) {
    final window = '${size.width.toInt()}×${size.height.toInt()} RU';
    for (final isPost in [false, true]) {
      final publication = isPost ? 'Post' : 'Request';
      testWidgets('$window: new $publication keeps recipients readable, '
          'reachable and in place through selection and filtering', (
        tester,
      ) async {
        final sync = buildTestRealtimeSync();
        addTearDown(sync.port.dispose);
        await withCopyEditor(
          tester,
          _EditorPeopleWire(),
          (router) async {
            if (isPost) {
              unawaited(router.createPost(draftId: savedPostId));
              final next = find.byKey(PostCreateScreen.nextButtonKey);
              await waitForEditorState(
                tester,
                () => next.hitTestable().evaluate().isNotEmpty,
                description: 'Post draft form has a Next button',
              );
              await tester.tap(next);
            } else {
              unawaited(
                router.createBeacon(
                  draftId: savedRequestId,
                  initialTab: kBeaconCreateTabRecipients,
                ),
              );
            }
            final picker = find.byType(ForwardRecipientPicker);
            await waitForEditorState(
              tester,
              () =>
                  picker.evaluate().isNotEmpty &&
                  tester
                          .element(picker)
                          .read<ForwardCubit>()
                          .state
                          .candidatesLoad
                      is ForwardCandidatesReady &&
                  recipientTags.hitTestable().evaluate().isNotEmpty,
              description: 'Recipients and their tag filter have loaded',
            );
            final cubit = tester.element(picker).read<ForwardCubit>();
            await checkTaggedPhoneRecipientJourney(
              tester,
              measureName: size.width < size.height,
              selected: () => cubit.state.selectedIds,
            );
          },
          locale: const Locale('ru'),
          surface: size,
          registerRemote: (remote, _) => GetIt.I
            ..registerSingleton<InvitationRepository>(
              InvitationRepository(remote),
              dispose: (repo) => repo.dispose(),
            )
            ..registerSingleton<PeopleTagsCase>(
              PeopleTagsCase(
                PeopleTagsRepository(remote),
                sync.case_,
                env: const Env(),
                logger: Logger('RecipientEditorTest'),
              ),
              dispose: (case_) => case_.dispose(),
            ),
        );
      });
    }
  }
}
