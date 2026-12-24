import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon/ui/dialog/beacon_delete_dialog.dart';

import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/my_work/domain/use_case/my_work_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/message/action_message_base.dart';
import 'package:tentura/ui/util/ui_utils.dart';

/// A blocked Request can only be dismissed or archived, never confirmed.
Future<bool?> confirmBeaconDelete(
  BuildContext context, {
  required BeaconStatus status,
  required bool hasEverHadCommitter,
  Future<void> Function()? onArchive,
}) {
  if (hasEverHadCommitter) {
    return BeaconDeleteDialog.show(context, onArchive: onArchive);
  }
  final l10n = L10n.of(context)!;
  final (title, body) = switch (status) {
    BeaconStatus.draft => (
      l10n.beaconDeleteDraftTitle,
      l10n.beaconDeleteDraftBody,
    ),
    BeaconStatus.open ||
    BeaconStatus.needsMoreHelp ||
    BeaconStatus.enoughHelp => (
      l10n.beaconDeleteOpenTitle,
      l10n.beaconDeleteOpenBody,
    ),
    _ => (l10n.confirmBeaconRemoval, l10n.beaconDeleteGenericBody),
  };
  return TenturaConfirmDialog.show(
    context: context,
    title: title,
    content: body,
    useRootNavigator: true,
    confirmLabel: l10n.buttonDelete,
    cancelLabel: l10n.buttonCancel,
    destructive: true,
  );
}

/// Archive from request detail (root route) where [MyWorkCubit] is not in the
/// tree. Desk list refreshes via [MyWorkCase.archiveBeacon]'s bookkeeping signal.
Future<void> archiveBeaconFromDetail(String beaconId) async {
  final userId = GetIt.I<AuthCubit>().state.currentAccountId;
  if (userId.isEmpty) return;
  await GetIt.I<MyWorkCase>().archiveBeacon(
    beaconId: beaconId,
    userId: userId,
  );
}

Future<void> runBeaconDeleteWithRetry(
  BuildContext context, {
  required Future<void> Function() delete,
}) async {
  try {
    await delete();
  } catch (_) {
    if (!context.mounted) return;
    final l10n = L10n.of(context)!;
    showSnackBar(
      context,
      isError: true,
      text: l10n.beaconDeleteFailedRetry,
      action: SnackBarAction(
        label: l10n.myWorkRetry,
        onPressed: () => unawaited(
          runBeaconDeleteWithRetry(context, delete: delete),
        ),
      ),
    );
  }
}

final class BeaconDeleteFailedMessage extends LocalizableActionMessage {
  const BeaconDeleteFailedMessage(this.onRetry);

  final void Function() onRetry;

  @override
  String get toEn => "Couldn't delete the request";

  @override
  String get toRu => 'Не удалось удалить запрос';

  @override
  LocalizableMessage get label => const _DeleteRetryLabel();

  @override
  void Function() get onPressed => onRetry;
}

final class _DeleteRetryLabel extends LocalizableMessage {
  const _DeleteRetryLabel();

  @override
  String get toEn => 'Try again';

  @override
  String get toRu => 'Повторить';
}
