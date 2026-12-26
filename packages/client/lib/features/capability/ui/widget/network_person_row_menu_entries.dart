import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/components/tentura_menu_item_label.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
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
    PopupMenuItem<void>(
      onTap: () => unawaited(_hideFromField(context, profile.id)),
      child: TenturaMenuItemLabel(
        icon: Icons.visibility_off_outlined,
        label: l10n.constellationHideFromField,
      ),
    ),
  ];
}

/// Hides the person after the server accepts it, pinned or not. It refuses
/// someone who is not on the viewer's Field at all.
Future<void> _hideFromField(BuildContext context, String personId) async {
  final l10n = L10n.of(context)!;
  final messenger = resolveSnackBarMessenger(context);
  final hideCase = GetIt.I<ConstellationFieldHideCase>();
  final kind = ConstellationFieldTargetKind.person.wireValue;
  void showError() => showSnackBarOn(
    messenger,
    text: l10n.errorGenericAction,
    isError: true,
  );
  try {
    await hideCase.hide(targetKind: kind, targetId: personId);
  } on Object {
    showError();
    return;
  }
  showUndoSnackBar(
    null,
    messenger: messenger,
    undoLabel: l10n.peopleTagsUndo,
    text: l10n.constellationHiddenFromFieldSnack,
    onUndo: () async {
      try {
        await hideCase.unhide(targetKind: kind, targetId: personId);
      } on Object {
        showError();
      }
    },
  );
}
