import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

typedef SuggestedTieTarget = ({String id, String name, bool hasAccount});

Future<SuggestedTieTarget?> showSuggestedTieSheet(
  BuildContext context, {
  required String fromName,
  required List<SuggestedTieTarget> targets,
  required Future<String> Function(String toId, PhantomTieKind kind) create,
}) => showTenturaAdaptiveSheet<SuggestedTieTarget>(
  context: context,
  builder: (_) => _SuggestedTieSheet(
    fromName: fromName,
    targets: targets,
    create: create,
  ),
);

class _SuggestedTieSheet extends StatefulWidget {
  const _SuggestedTieSheet({
    required this.fromName,
    required this.targets,
    required this.create,
  });

  final String fromName;
  final List<SuggestedTieTarget> targets;
  final Future<String> Function(String toId, PhantomTieKind kind) create;

  @override
  State<_SuggestedTieSheet> createState() => _SuggestedTieSheetState();
}

class _SuggestedTieSheetState extends State<_SuggestedTieSheet> {
  SuggestedTieTarget? _target;
  var _kind = PhantomTieKind.knowEachOther;
  bool _saving = false;
  bool _failed = false;

  void _chooseTarget(SuggestedTieTarget? target) {
    setState(() {
      _target = target;
      _failed = false;
    });
  }

  Future<void> _save(SuggestedTieTarget target) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.create(target.id, _kind);
    } on Exception {
      if (mounted) {
        setState(() {
          _saving = false;
          _failed = true;
        });
      }
      return;
    }
    if (mounted) Navigator.of(context).pop(target);
  }

  String _kindLabel(L10n l10n, PhantomTieKind kind, String toName) =>
      switch (kind) {
        PhantomTieKind.knowEachOther => l10n.suggestedTieKnowEachOther,
        PhantomTieKind.fromVouchesTo => l10n.suggestedTieFromVouchesTo(
          widget.fromName,
          toName,
        ),
        PhantomTieKind.toVouchesFrom => l10n.suggestedTieToVouchesFrom(
          widget.fromName,
          toName,
        ),
      };

  ListTile _targetTile(
    L10n l10n,
    SuggestedTieTarget target, {
    required VoidCallback? onTap,
  }) => ListTile(
    title: Text(target.name),
    subtitle: target.hasAccount
        ? null
        : TenturaStatusText(l10n.constellationPhantomStatus),
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final theme = Theme.of(context);
    final target = _target;
    return TenturaSheetDismissGuard(
      isDirty: false,
      canDismiss: !_saving,
      child: Padding(
        padding: tt.cardPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.suggestedTieSheetTitle,
              style: theme.textTheme.titleLarge,
            ),
            Text(widget.fromName, style: theme.textTheme.titleMedium),
            SizedBox(height: tt.sectionGap),
            if (target == null) ...[
              Text(
                l10n.suggestedTieChoosePerson,
                style: theme.textTheme.titleSmall,
              ),
              if (widget.targets.isEmpty)
                TenturaStatusText(l10n.suggestedTieNoTargets, maxLines: null)
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: widget.targets.length,
                    itemBuilder: (_, index) {
                      final candidate = widget.targets[index];
                      return _targetTile(
                        l10n,
                        candidate,
                        onTap: () => _chooseTarget(candidate),
                      );
                    },
                  ),
                ),
            ] else
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _targetTile(
                        l10n,
                        target,
                        onTap: _saving ? null : () => _chooseTarget(null),
                      ),
                      RadioGroup<PhantomTieKind>(
                        groupValue: _kind,
                        onChanged: (kind) {
                          if (_saving || kind == null) return;
                          setState(() => _kind = kind);
                        },
                        child: Column(
                          children: [
                            for (final kind in PhantomTieKind.values)
                              RadioListTile<PhantomTieKind>(
                                value: kind,
                                enabled: !_saving,
                                title: Text(
                                  _kindLabel(l10n, kind, target.name),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (_failed)
                        TenturaStatusText(
                          l10n.suggestedTieCreateError,
                          tone: TenturaTone.danger,
                          maxLines: null,
                        ),
                    ],
                  ),
                ),
              ),
            SizedBox(height: tt.sectionGap),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  child: Text(l10n.buttonCancel),
                ),
                SizedBox(width: tt.rowGap),
                FilledButton(
                  onPressed: target == null || _saving
                      ? null
                      : () => _save(target),
                  child: Text(l10n.buttonSave),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
