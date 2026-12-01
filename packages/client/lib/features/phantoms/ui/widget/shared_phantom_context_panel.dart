import 'package:flutter/material.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/entity/phantom.dart';

class SharedPhantomContextPanel extends StatefulWidget {
  const SharedPhantomContextPanel({
    required this.person,
    required this.onChanged,
    required this.onClose,
    super.key,
  });

  final SharedPhantom person;
  final Future<void> Function() onChanged;
  final VoidCallback onClose;

  @override
  State<SharedPhantomContextPanel> createState() =>
      _SharedPhantomContextPanelState();
}

class _SharedPhantomContextPanelState extends State<SharedPhantomContextPanel> {
  bool _busy = false;

  Future<void> _submit(
    Future<void> Function(PhantomActions, String) send,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await send(PhantomActions(), widget.person.id);
    } on Exception catch (error, trace) {
      if (!mounted) return;
      showSnackBar(
        context,
        text: L10n.of(context)!.errorGenericAction,
        isError: true,
        error: error,
        stackTrace: trace,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshAndClose([String? shareCode]) async {
    if (!mounted) return;
    final onChanged = widget.onChanged;
    if (shareCode != null) {
      await ShareCodeDialog.show(
        context,
        header: L10n.of(context)!.inviteAction,
        link: inviteShareUri(shareCode),
      );
    }
    await onChanged();
    if (mounted) widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final person = widget.person;
    final ownerNames = [
      person.owner.displayName,
      for (final owner in person.additionalVisibleOwners) owner.displayName,
    ].join(', ');
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(tt.cardRadius),
      child: SingleChildScrollView(
        padding: tt.cardPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    person.displayName,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: l10n.buttonClose,
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            TenturaStatusText(l10n.constellationPhantomStatus, maxLines: null),
            TenturaStatusText(
              l10n.sharedPlaceholderAttribution(
                ownerNames,
                person.otherOwnerCount,
              ),
              maxLines: null,
            ),
            SizedBox(height: tt.sectionGap),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _submit((actions, id) async {
                      await actions.addToMyMap(id);
                      await _refreshAndClose();
                    }),
              child: Text(l10n.sharedPlaceholderAdd(person.displayName)),
            ),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _submit((actions, id) async {
                      await _refreshAndClose(
                        await actions.inviteFromShared(id),
                      );
                    }),
              child: Text(l10n.sharedPlaceholderInvite),
            ),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _submit((actions, id) async {
                      await actions.requestRemoval(id);
                      if (mounted) widget.onClose();
                    }),
              child: Text(
                l10n.sharedPlaceholderAskRemoval(person.owner.displayName),
              ),
            ),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => context.read<ScreenCubit>().showComplaint(person.id),
              child: Text(l10n.sharedPlaceholderReport),
            ),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _submit((actions, id) async {
                      await actions.hideSharedEntry(id);
                      await _refreshAndClose();
                    }),
              child: Text(l10n.constellationHideFromField),
            ),
          ],
        ),
      ),
    );
  }
}
