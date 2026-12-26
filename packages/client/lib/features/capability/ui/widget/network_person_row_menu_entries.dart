import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/components/tentura_menu_item_label.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/model/person_action_policy.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/undo_snack_bar.dart';

/// The People row's own entries of the person menu, after «Add to tag…»; the
/// other users of `personMenuEntries` do not get them.
List<PopupMenuEntry<void>> networkPersonRowMenuTrailing(
  BuildContext context, {
  required Profile profile,
}) {
  final l10n = L10n.of(context)!;
  final hideCase = GetIt.I.maybeGet<ConstellationFieldHideCase>();
  final viewerId = GetIt.I.maybeGet<AuthCubit>()?.state.currentAccountId ?? '';
  final canHide = hideCase != null &&
      viewerId.isNotEmpty &&
      hideCase.canHidePersonOnField(
        viewerId: viewerId,
        personId: profile.id,
      );
  // The same picker entry and conditions as on the person's profile.
  final policy = PersonActionPolicy.from(
    profile,
    isSelf: false,
    isBlocked: false,
  );
  return [
    if (policy.canDirectSendRequest || policy.showRequestOptions)
      PopupMenuItem<void>(
        onTap: () =>
            context.read<ScreenCubit>().showForwardToPerson(profile.id),
        child: TenturaMenuItemLabel(
          icon: policy.canDirectSendRequest
              ? Icons.send_outlined
              : Icons.alt_route_outlined,
          label: policy.canDirectSendRequest
              ? l10n.profileSendRequestTo
              : l10n.profileRequestOptions,
        ),
      ),
    if (canHide)
      PopupMenuItem<void>(
        onTap: () => unawaited(_hideFromField(context, profile.id)),
        child: TenturaMenuItemLabel(
          icon: Icons.visibility_off_outlined,
          label: l10n.constellationHideFromField,
        ),
      ),
  ];
}

Future<void> _hideFromField(BuildContext context, String personId) async {
  final l10n = L10n.of(context)!;
  final messenger = resolveSnackBarMessenger(context);
  final hideCase = GetIt.I<ConstellationFieldHideCase>();
  final viewerId = GetIt.I<AuthCubit>().state.currentAccountId;
  final result = await hideCase.hidePersonFromField(
    viewerId: viewerId,
    personId: personId,
  );
  if (!context.mounted) return;
  switch (result.outcome) {
    case ConstellationPersonFieldHideOutcome.notOnField:
      showSnackBarOn(
        messenger,
        text: l10n.constellationHidePersonNotOnField,
        isError: true,
      );
      return;
    case ConstellationPersonFieldHideOutcome.failed:
      showSnackBarOn(
        messenger,
        text: l10n.errorGenericAction,
        isError: true,
      );
      return;
    case ConstellationPersonFieldHideOutcome.staleAccount:
      return;
    case ConstellationPersonFieldHideOutcome.hidden:
      break;
  }
  final generationAtHide = result.generation;
  showUndoSnackBar(
    null,
    messenger: messenger,
    undoLabel: l10n.peopleTagsUndo,
    text: l10n.constellationHiddenFromFieldSnack,
    onUndo: () async {
      final undone = await hideCase.undoHidePersonFromField(
        personId: personId,
        generationAtHide: generationAtHide,
      );
      if (!undone) {
        showSnackBarOn(
          messenger,
          text: l10n.errorGenericAction,
          isError: true,
        );
      }
    },
  );
}