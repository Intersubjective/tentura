import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/components/tentura_menu_item_label.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/model/person_action_policy.dart';
import 'package:tentura/ui/util/ui_utils.dart';

/// Extra People network-row menu entries; other person-menu call sites omit these.
List<PopupMenuEntry<void>> networkPersonRowMenuTrailing(
  BuildContext context, {
  required Profile profile,
}) {
  final l10n = L10n.of(context)!;
  final policy = PersonActionPolicy.from(
    profile,
    isSelf: false,
    isBlocked: false,
  );
  final entries = <PopupMenuEntry<void>>[];

  if (policy.canDirectSendRequest || policy.showRequestOptions) {
    entries.add(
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
    );
  }

  if (GetIt.I.isRegistered<ConstellationFieldHideCase>()) {
    entries.add(
      PopupMenuItem<void>(
        onTap: () => unawaited(
          _hidePersonFromField(context, profileId: profile.id),
        ),
        child: TenturaMenuItemLabel(
          icon: Icons.visibility_off_outlined,
          label: l10n.constellationHideFromField,
        ),
      ),
    );
  }

  return entries;
}

ConstellationCubit? _tryConstellationCubit(BuildContext context) {
  try {
    return context.read<ConstellationCubit>();
  } on ProviderNotFoundException {
    return null;
  }
}

Future<void> _hidePersonFromField(
  BuildContext context, {
  required String profileId,
}) async {
  final l10n = L10n.of(context)!;
  final cubit = _tryConstellationCubit(context);
  if (cubit != null) {
    final snapshot = cubit.beginHideFromField(
      targetKind: ConstellationFieldTargetKind.person,
      beaconId: profileId,
    );
    if (snapshot == null) {
      showSnackBar(context, text: l10n.errorGenericAction, isError: true);
      return;
    }
    final hideCase = cubit.fieldHideCase;
    if (hideCase == null) {
      cubit.cancelHideFromField(snapshot, beaconId: profileId);
      return;
    }
    try {
      await hideCase.hide(
        targetKind: ConstellationFieldTargetKind.person.wireValue,
        targetId: profileId,
      );
      cubit.noteHiddenByYouCountDelta(1);
    } on Object {
      if (context.mounted) {
        cubit.cancelHideFromField(snapshot, beaconId: profileId);
        showSnackBar(context, text: l10n.errorGenericAction, isError: true);
      } else {
        cubit.cancelHideFromField(snapshot, beaconId: profileId);
      }
    }
    return;
  }

  final hideCase = GetIt.I<ConstellationFieldHideCase>();
  try {
    await hideCase.hide(
      targetKind: ConstellationFieldTargetKind.person.wireValue,
      targetId: profileId,
    );
  } on Object {
    if (context.mounted) {
      showSnackBar(context, text: l10n.errorGenericAction, isError: true);
    }
  }
}
