import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/localizable.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_plan/ui/bloc/plan_edit_state.dart'
    show PlanLimits;
import 'package:tentura/features/beacon_plan/ui/util/plan_presenter.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/baton_select_result.dart';

/// «Create a plan step with {name}?» (#479, D9): offered once, right after
/// the author picks who takes a «Who'll take it?» ask. The title is prefilled
/// from the ask and editable; «Not now» creates nothing.
///
/// [onCreate] returns null when the step is in the plan. On failure it
/// returns the error to display here, and a retry reconciles the same step id.
class RoomBatonPlanStepSheet extends StatefulWidget {
  const RoomBatonPlanStepSheet({
    required this.offer,
    required this.onCreate,
    super.key,
  });

  static Future<void> show(
    BuildContext context, {
    required BatonPlanStepOffer offer,
    required Future<Exception?> Function(String title) onCreate,
  }) => showTenturaAdaptiveSheet<void>(
    context: context,
    useRootNavigator: true,
    builder: (_) => RoomBatonPlanStepSheet(offer: offer, onCreate: onCreate),
  );

  final BatonPlanStepOffer offer;
  final Future<Exception?> Function(String title) onCreate;

  @override
  State<RoomBatonPlanStepSheet> createState() => _RoomBatonPlanStepSheetState();
}

class _RoomBatonPlanStepSheetState extends State<RoomBatonPlanStepSheet> {
  late final _controller = TextEditingController(text: widget.offer.title);

  bool _saving = false;
  Exception? _failure;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// The server counts the title in UTF-16 units, which the field's
  /// character counter does not (an emoji is one character, two units).
  bool get _canCreate {
    final title = _controller.text.trim();
    return !_saving &&
        title.isNotEmpty &&
        title.length <= PlanLimits.maxTitleLength;
  }

  Future<void> _create() async {
    if (!_canCreate) return;
    setState(() {
      _saving = true;
      _failure = null;
    });
    final route = ModalRoute.of(context);
    final failure = await widget.onCreate(_controller.text.trim());
    if (!mounted || route?.isActive == false) return;
    if (failure == null && route?.isCurrent == true) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _failure = failure;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final name = widget.offer.assigneeName;
    final coName = widget.offer.coAssigneeName;
    final failure = _failure;
    return TenturaSheetBody.form(
      header: TenturaSheetHeader(
        title: l10n.batonPlanStepPromptTitle(name),
      ),
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_saving || failure != null) ...[
            Semantics(
              liveRegion: true,
              child: TenturaNotice(
                tone: failure == null ? TenturaTone.info : TenturaTone.danger,
                message: switch (failure) {
                  null => l10n.beaconCreateAutosaving,
                  LocalizableException() => failure.toL10n(l10n.localeName),
                  LocalizableMessage() => failure.toL10n(l10n.localeName),
                  _ => planErrorText(failure, l10n),
                },
              ),
            ),
            SizedBox(height: tt.rowGap),
          ],
          TenturaSheetActions(
            cancelLabel: l10n.batonPlanStepNotNow,
            onCancel: () => Navigator.of(context).pop(),
            primaryLabel: l10n.batonPlanStepCreate,
            onPrimary: _canCreate ? _create : null,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            coName == null
                ? l10n.batonPlanStepPromptBody(name)
                : l10n.batonPlanStepPromptBodyPair(coName),
            style: TenturaText.bodySmall(tt.textMuted),
          ),
          SizedBox(height: tt.sectionGap),
          TextField(
            controller: _controller,
            readOnly: _saving,
            maxLength: PlanLimits.maxTitleLength,
            decoration: tenturaNoteInputDecoration(
              context,
              labelText: l10n.batonPlanStepTitleLabel,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _create(),
            onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          ),
        ],
      ),
    );
  }
}
