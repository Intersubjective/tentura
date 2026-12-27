import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/forward/domain/forward_target_profile.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/beacon_create_cubit.dart';

/// Second step of budding a Request from a Post (plan D1): the shared Forward
/// recipient picker over the Post's members (the [ForwardCubit] above this
/// widget), headed by the explanation and the many-invites warning, and
/// «Close the post» for the Post's author.
class PostBudInviteStep extends StatelessWidget {
  const PostBudInviteStep({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final explanationStyle = TenturaText.bodySmall(tt.textMuted);
    return BlocSelector<BeaconCreateCubit, BeaconCreateState, PostBudForm?>(
      selector: (state) => state.postBud,
      builder: (context, bud) =>
          BlocSelector<ForwardCubit, ForwardState, (int, bool?)>(
            selector: (invite) => (
              invite.selectedIds.length,
              bud != null && bud.canClosePost(invite)
                  ? bud.closePost(invite)
                  : null,
            ),
            builder: (context, selection) {
              final (ticked, closePost) = selection;
              return Column(
                key: const Key('PostBud.InviteStep'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ForwardRecipientPicker(
                      beaconId: '',
                      embedded: true,
                      copyProfile: ForwardTargetProfile.postBudInvite,
                      recipientNoteHint: l10n.postBudInviteNoteHint,
                      header: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: tt.screenHPadding,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              l10n.postBudInviteExplanation,
                              style: explanationStyle,
                            ),
                            SizedBox(height: tt.rowGap),
                            Text(
                              closePost == true
                                  ? l10n.postBudInvitePrivacyHintClosingPost
                                  : l10n.postBudInvitePrivacyHint,
                              style: explanationStyle,
                            ),
                            SizedBox(height: tt.rowGap),
                            TenturaAnimatedHeight(
                              child: ticked <= kPostBudInviteWarningAbove
                                  ? const SizedBox.shrink()
                                  : Padding(
                                      padding: EdgeInsets.only(
                                        bottom: tt.rowGap,
                                      ),
                                      child: TenturaNotice(
                                        key: const Key('PostBud.ManyWarning'),
                                        icon: Icons.warning_amber_rounded,
                                        message: l10n.postBudInviteManyWarning(
                                          ticked,
                                        ),
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // Only the Post's author may close it (#666).
                  if (closePost != null) ...[
                    const TenturaHairlineDivider(),
                    CheckboxListTile(
                      key: const Key('PostBud.ClosePost'),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: tt.screenHPadding,
                      ),
                      controlAffinity: ListTileControlAffinity.leading,
                      value: closePost,
                      onChanged: (value) => context
                          .read<BeaconCreateCubit>()
                          .setBudClosePost(value ?? false),
                      title: Text(
                        l10n.postBudClosePost,
                        style: TenturaText.bodyMedium(tt.text),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
    );
  }
}

/// The bud form's warnings under the discoverability control: the Post was
/// seen by its members only, and its forwarding was off.
class PostBudFormWarnings extends StatelessWidget {
  const PostBudFormWarnings({
    required this.showDiscoverable,
    required this.showForwarding,
    super.key,
  });

  final bool showDiscoverable;
  final bool showForwarding;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return TenturaAnimatedHeight(
      child: !showDiscoverable && !showForwarding
          ? const SizedBox.shrink()
          : Padding(
              padding: EdgeInsets.only(
                left: tt.cardPadding.left,
                right: tt.rowGap,
                bottom: tt.cardPadding.bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showDiscoverable) ...[
                    TenturaNotice(
                      key: const Key('PostBud.DiscoverableWarning'),
                      icon: Icons.visibility_outlined,
                      message: l10n.postBudDiscoverableWarning,
                    ),
                    SizedBox(height: tt.rowGap),
                  ],
                  if (showForwarding) ...[
                    TenturaNotice(
                      key: const Key('PostBud.ForwardingWarning'),
                      icon: Icons.north_east,
                      message: l10n.postBudForwardingWarning,
                    ),
                    SizedBox(height: tt.rowGap),
                  ],
                ],
              ),
            ),
    );
  }
}
