import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import 'package:tentura/features/capability/ui/widget/capability_chip_set.dart';

/// Edits the viewer's private capability labels of a profile.
///
/// Automatically acquired tags are distinguished from manual labels.
class EditCapabilitiesDialog extends StatefulWidget {
  const EditCapabilitiesDialog._({
    required this.subjectId,
    required this.subjectName,
    required this.initialSlugs,
    required this.automaticSlugs,
    required this.onSaved,
  });

  final String subjectId;
  final String subjectName;
  final Set<String> initialSlugs;
  final Set<String> automaticSlugs;
  final void Function(List<String> slugs, Set<String> automaticSlugs) onSaved;

  static Future<void> show(
    BuildContext context, {
    required String subjectId,
    required String subjectName,
    required List<CapabilityWithSource> currentVisible,
    required void Function(List<String>, Set<String>) onSaved,
  }) async {
    await showTenturaAdaptiveSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      showSnackBars: true,
      builder: (_) => EditCapabilitiesDialog._(
        subjectId: subjectId,
        subjectName: subjectName,
        initialSlugs: currentVisible.map((c) => c.slug).toSet(),
        automaticSlugs: currentVisible
            .where((c) => !c.hasManualLabel)
            .map((c) => c.slug)
            .toSet(),
        onSaved: onSaved,
      ),
    );
  }

  @override
  State<EditCapabilitiesDialog> createState() => _EditCapabilitiesDialogState();
}

class _EditCapabilitiesDialogState extends State<EditCapabilitiesDialog> {
  late Set<String> _selected;
  bool _saving = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _selected = Set.from(widget.initialSlugs);
  }

  bool get _isDirty =>
      _selected.length != widget.initialSlugs.length ||
      !_selected.containsAll(widget.initialSlugs);

  Future<void> _save() async {
    final slugs = _selected.toList();
    setState(() => _saving = true);
    try {
      await GetIt.I<CapabilityRepositoryPort>().setViewerVisible(
        subjectId: widget.subjectId,
        slugs: slugs,
      );
      if (mounted) {
        widget.onSaved(slugs, widget.automaticSlugs);
        unawaited(
          Future.delayed(Duration.zero, () {
            if (mounted) Navigator.of(context).pop();
          }),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSnackBar(context, text: e.toString(), isError: true, error: e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    return TenturaSheetDismissGuard(
      isDirty: _isDirty,
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (_, scrollController) {
          final tt = context.tt;
          return TenturaSheetBody.sliver(
            header: TenturaSheetHeader(
              title: l10n.capabilityEditorTitle(widget.subjectName),
              closeEnabled: !_saving,
              trailing: _saving
                  ? SizedBox.square(
                      dimension: tt.iconSize,
                      child: const TenturaCircularProgress(strokeWidth: 2),
                    )
                  : null,
            ),
            footer: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: tt.screenHPadding,
                vertical: tt.rowGap,
              ),
              child: TenturaSheetActions(
                cancelLabel: l10n.buttonCancel,
                onCancel: _saving
                    ? null
                    : () => Navigator.of(context).maybePop(),
                primaryLabel: l10n.buttonSave,
                onPrimary: _saving ? null : _save,
              ),
            ),
            scrollViewBuilder: (sliver) => CustomScrollView(
              controller: scrollController,
              slivers: [sliver],
            ),
            sliver: SliverList.list(
              children: [
                Text(
                  l10n.capabilityTagsDisclosure(widget.subjectName),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                SizedBox(height: tt.rowGap),
                TenturaSearchField(
                  hintText: l10n.capabilitySearchLabel,
                  onChanged: (q) => setState(() => _query = q),
                ),
                SizedBox(height: tt.rowGap),
                CapabilityChipSet(
                  selectedSlugs: _selected,
                  automaticSlugs: widget.automaticSlugs,
                  query: _query,
                  onChanged: (s) => setState(() => _selected = s),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
