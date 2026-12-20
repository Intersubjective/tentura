import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import '../../domain/exception.dart';

String suggestedTieLabel(
  L10n l10n,
  PhantomTieKind kind,
  String from,
  String to,
) => switch (kind) {
  PhantomTieKind.knowEachOther => l10n.suggestedTieKnowEachOther,
  PhantomTieKind.fromVouchesTo => l10n.suggestedTieFromVouchesTo(from, to),
  PhantomTieKind.toVouchesFrom => l10n.suggestedTieToVouchesFrom(from, to),
};

typedef SuggestedTieTarget = ({String id, String name, bool hasAccount});

Future<SuggestedTieTarget?> showSuggestedTieSheet(
  BuildContext context, {
  required Map<String, List<String>> existing,
  required String fromName,
  required List<SuggestedTieTarget> targets,
  required Future<String> Function(String toId, PhantomTieKind kind) create,
}) => showTenturaAdaptiveSheet<SuggestedTieTarget>(
  context: context,
  builder: (_) => _SuggestedTieSheet(
    existing: existing,
    fromName: fromName,
    targets: targets,
    create: create,
  ),
);

class _SuggestedTieSheet extends StatefulWidget {
  const _SuggestedTieSheet({
    required this.existing,
    required this.fromName,
    required this.targets,
    required this.create,
  });

  final Map<String, List<String>> existing;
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
  Exception? _failure;

  void _chooseTarget(SuggestedTieTarget? target) {
    setState(() {
      _target = target;
      _failure = null;
    });
  }

  Future<void> _save(SuggestedTieTarget target) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failure = null;
    });
    try {
      await widget.create(target.id, _kind);
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _failure = error;
        });
      }
      return;
    }
    if (mounted) Navigator.of(context).pop(target);
  }

  ListTile _targetTile(
    L10n l10n,
    SuggestedTieTarget target, {
    required VoidCallback? onTap,
  }) => ListTile(
    title: Text(target.name),
    subtitle: switch (widget.existing[target.id]) {
      final labels? when _target == null => TenturaStatusText(
        [
          if (!target.hasAccount) l10n.constellationPhantomStatus,
          '${l10n.suggestedTieExisting}: ${labels.join(', ')}',
        ].join(' · '),
        maxLines: null,
      ),
      _ =>
        target.hasAccount
            ? null
            : TenturaStatusText(l10n.constellationPhantomStatus),
    },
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
                          setState(() {
                            _kind = kind;
                            _failure = null;
                          });
                        },
                        child: Column(
                          children: [
                            for (final kind in PhantomTieKind.values)
                              RadioListTile<PhantomTieKind>(
                                value: kind,
                                enabled: !_saving,
                                title: Text(
                                  suggestedTieLabel(
                                    l10n,
                                    kind,
                                    widget.fromName,
                                    target.name,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (_failure != null)
                        TenturaStatusText(
                          _failure is PhantomTieDuplicateException
                              ? l10n.suggestedTieDuplicate
                              : l10n.suggestedTieCreateError,
                          tone: TenturaTone.danger,
                          maxLines: null,
                        ),
                    ],
                  ),
                ),
              ),
            SizedBox(height: tt.sectionGap),
            TenturaSheetActions(
              cancelLabel: l10n.buttonCancel,
              onCancel: _saving ? null : () => Navigator.of(context).pop(),
              primaryLabel: l10n.buttonSave,
              onPrimary: target == null || _saving ? null : () => _save(target),
            ),
          ],
        ),
      ),
    );
  }
}
