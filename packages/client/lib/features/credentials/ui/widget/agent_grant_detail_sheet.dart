import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/friends/ui/dialog/friend_removal_confirmation.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_dispatcher.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/date_format.dart';

import '../../domain/entity/agent_grant.dart';
import '../../domain/entity/agent_operation.dart';
import '../bloc/credentials_cubit.dart';

Future<void> showAgentGrantDetails(
  BuildContext context,
  CredentialsCubit cubit,
  AgentGrant initialGrant,
) async {
  await showTenturaAdaptiveSheet<void>(
    context: context,
    limitCompactHeight: true,
    showSnackBars: true,
    builder: (_) => _AgentGrantDetailSheet(cubit, initialGrant),
  );
}

/// The existing grant sheet body, with state for its editable budget draft.
/// The shared adaptive sheet owns the route, not feature-specific form state.
class _AgentGrantDetailSheet extends StatefulWidget {
  const _AgentGrantDetailSheet(this.cubit, this.initialGrant);

  final CredentialsCubit cubit;
  final AgentGrant initialGrant;

  @override
  State<_AgentGrantDetailSheet> createState() => _AgentGrantDetailSheetState();
}

class _AgentGrantDetailSheetState extends State<_AgentGrantDetailSheet> {
  final _form = GlobalKey<FormState>();
  late String _storedBudget = _budgetText(_currentGrant(widget.cubit.state));
  late final _budgetController = TextEditingController(text: _storedBudget);

  late Future<AgentOperationPage> _activity = widget.cubit.fetchAgentOperations(
    widget.initialGrant.id,
  );
  bool _updatingActivity = false;

  // Loading and undoing both replace the displayed page. Serialize them so
  // neither can overwrite the other's rows with a stale snapshot.
  Future<void> _updateActivity(
    Future<AgentOperationPage?> Function() update,
  ) async {
    if (_updatingActivity) return;
    setState(() => _updatingActivity = true);
    try {
      final page = await update();
      if (mounted && page != null) _activity = SynchronousFuture(page);
    } on Object catch (error) {
      if (mounted) dispatchUiEffect(context, ShowError(error));
    } finally {
      if (mounted) setState(() => _updatingActivity = false);
    }
  }

  Future<void> _showMore(AgentOperationPage page, String cursor) =>
      _updateActivity(() async {
        final next = await widget.cubit.fetchAgentOperations(
          widget.initialGrant.id,
          cursor: cursor,
        );
        return (
          items: [...page.items, ...next.items],
          nextCursor: next.nextCursor,
        );
      });

  Future<void> _confirmUndo(
    AgentOperation operation,
    AgentOperationPage page,
    L10n l10n,
    String activityLabel,
  ) => _updateActivity(() async {
    final confirmed = await TenturaConfirmDialog.show(
      context: context,
      title: l10n.assistantActivityUndoTitle,
      content: activityLabel,
      confirmLabel: l10n.assistantActivityUndo,
      cancelLabel: l10n.buttonCancel,
    );
    if (!mounted || confirmed != true) return null;
    final applied = await runWithTrustWarning(
      context,
      (confirmed) => widget.cubit.undoAgentOperation(
        operation.id,
        confirmTrustLoss: confirmed,
      ),
    );
    if (!applied) return null;
    return (
      items: [
        for (final item in page.items)
          if (item.id == operation.id) item.markUndone() else item,
      ],
      nextCursor: page.nextCursor,
    );
  });

  Widget _buildActivity(L10n l10n) => FutureBuilder<AgentOperationPage>(
    future: _activity,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TenturaNotice(message: l10n.errorGenericAction);
      }
      final page = snapshot.data;
      if (page == null) {
        return const Center(child: TenturaCircularProgress());
      }
      if (page.items.isEmpty) {
        return TenturaNotice(message: l10n.assistantActivityEmpty);
      }
      final labels = _activityLabels(page.items, l10n);
      return Column(
        children: [
          for (final (index, operation) in page.items.indexed)
            TenturaListRow(
              inset: TenturaListRowInset.none,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (operation.effects.isEmpty)
                    Text(l10n.assistantActivityUnnamedEffect),
                  for (final effect in operation.effects)
                    Text(
                      effect.removed
                          ? l10n.assistantActivityRemovedPerson
                          : effect.name ?? l10n.assistantActivityUnnamedEffect,
                    ),
                ],
              ),
              subtitle: TenturaMetaText(
                labels[index],
                maxLines: 2,
              ),
              supporting: switch (operation.undoStatus) {
                AgentOperationUndoStatus.available => null,
                AgentOperationUndoStatus.unavailable => TenturaStatusText(
                  l10n.assistantActivityCannotUndo,
                  maxLines: null,
                ),
                AgentOperationUndoStatus.undone => TenturaStatusText(
                  l10n.assistantActivityUndone,
                  maxLines: null,
                ),
              },
              trailing:
                  operation.undoStatus == AgentOperationUndoStatus.available
                  ? TenturaTextAction(
                      label: l10n.assistantActivityUndo,
                      minInteractive: true,
                      onPressed: _updatingActivity
                          ? null
                          : () => _confirmUndo(
                              operation,
                              page,
                              l10n,
                              labels[index],
                            ),
                    )
                  : null,
            ),
          if (page.nextCursor case final cursor?)
            TenturaTextAction(
              label: l10n.assistantActivityShowMore,
              minInteractive: true,
              onPressed: _updatingActivity
                  ? null
                  : () => _showMore(page, cursor),
            ),
        ],
      );
    },
  );

  AgentGrant? _currentGrant(CredentialsState state) => state.agentGrants
      ?.where((grant) => grant.id == widget.initialGrant.id)
      .firstOrNull;

  String _budgetText(AgentGrant? grant) =>
      (grant ?? widget.initialGrant).policy.dailyOutwardBudget?.toString() ??
      '';

  @override
  void dispose() {
    _budgetController.dispose();
    super.dispose();
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocConsumer<CredentialsCubit, CredentialsState>(
    bloc: widget.cubit,
    listener: (context, state) {
      final storedBudget = _budgetText(_currentGrant(state));
      if (storedBudget == _storedBudget) return;
      // Refresh untouched input without replacing a draft from this sheet.
      if (_budgetController.text == _storedBudget) {
        _budgetController.text = storedBudget;
      }
      _storedBudget = storedBudget;
    },
    builder: (context, state) {
      final current = _currentGrant(state);
      final initialGrant = widget.initialGrant;
      final cubit = widget.cubit;
      final grant = current ?? initialGrant;
      final canEdit =
          current != null && !grant.revoked && !state.isUpdatingGrant;
      final scopes = {...initialGrant.scopes, ...grant.scopes};
      final l10n = L10n.of(context)!;
      final tt = context.tt;
      final theme = Theme.of(context);

      Future<void> saveBudget() async {
        final fields = _form.currentState;
        if (fields == null || !fields.validate()) return;
        final draft = _budgetController.text;
        final budget = int.tryParse(draft.trim(), radix: 10);
        if (await cubit.setGrantBudget(grant.id, budget) && context.mounted) {
          final saved = budget?.toString() ?? '';
          if (_storedBudget == saved &&
              draft != saved &&
              _budgetController.text == draft) {
            _budgetController.text = saved;
          }
          FocusScope.of(context).unfocus();
        }
      }

      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          tt.screenHPadding,
          tt.rowGap,
          tt.screenHPadding,
          tt.sectionGap + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                grant.clientName ?? l10n.assistantGrantUnnamed,
                style: theme.textTheme.titleLarge,
              ),
              if (scopes.isNotEmpty) ...[
                TenturaSectionHeader(
                  spacing: SectionSpacing.separated,
                  label: l10n.assistantGrantPermissions,
                ),
                for (final scope in scopes)
                  SwitchListTile(
                    title: Text(_scopeLabel(l10n, scope)),
                    contentPadding: EdgeInsets.zero,
                    value: grant.scopes.contains(scope),
                    onChanged: canEdit && grant.scopes.contains(scope)
                        ? (_) => cubit.disableGrantScope(grant.id, scope)
                        : null,
                  ),
              ],
              TenturaSectionHeader(
                spacing: SectionSpacing.separated,
                label: l10n.assistantGrantConfirmation,
              ),
              RadioGroup<AgentConfirmMode>(
                groupValue: grant.policy.confirmMode,
                onChanged: (mode) {
                  if (mode != null) {
                    unawaited(cubit.setGrantConfirmation(grant.id, mode));
                  }
                },
                child: Column(
                  children: [
                    for (final mode in AgentConfirmMode.values)
                      RadioListTile<AgentConfirmMode>(
                        value: mode,
                        enabled: canEdit,
                        contentPadding: EdgeInsets.zero,
                        title: Text(_confirmLabel(l10n, mode)),
                      ),
                  ],
                ),
              ),
              TenturaSectionHeader(
                spacing: SectionSpacing.separated,
                label: l10n.assistantGrantAdmission,
              ),
              DropdownButton<AgentAdmissionMode>(
                isExpanded: true,
                value: grant.policy.admissionMode,
                items: [
                  for (final mode in AgentAdmissionMode.values)
                    DropdownMenuItem(
                      value: mode,
                      child: Text(_admissionLabel(l10n, mode)),
                    ),
                ],
                onChanged: canEdit
                    ? (mode) {
                        if (mode != null) {
                          unawaited(cubit.setGrantAdmission(grant.id, mode));
                        }
                      }
                    : null,
              ),
              SizedBox(height: tt.sectionGap),
              TextFormField(
                controller: _budgetController,
                enabled: canEdit,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: l10n.assistantGrantDailyBudget,
                  helperText: l10n.assistantGrantBudgetHint,
                  helperMaxLines: 2,
                ),
                validator: (value) {
                  final input = value?.trim() ?? '';
                  if (input.isEmpty) return null;
                  final amount = int.tryParse(input, radix: 10);
                  return amount == null || amount < 0 || amount > 2147483647
                      ? l10n.assistantGrantBudgetInvalid
                      : null;
                },
                onFieldSubmitted: canEdit ? (_) => saveBudget() : null,
              ),
              if (!grant.revoked) ...[
                SizedBox(height: tt.rowGap),
                TenturaSheetActions(
                  primaryLabel: l10n.buttonSave,
                  onPrimary: canEdit ? saveBudget : null,
                ),
                SizedBox(height: tt.sectionGap),
                TenturaMenuTile(
                  icon: Icons.link_off,
                  title: l10n.assistantGrantRevoke,
                  opensPage: false,
                  destructive: true,
                  onTap: canEdit
                      ? () => _confirmRevoke(context, cubit, grant.id, l10n)
                      : null,
                ),
              ],
              TenturaSectionHeader(
                spacing: SectionSpacing.separated,
                label: l10n.assistantActivityTitle,
              ),
              _buildActivity(l10n),
            ],
          ),
        ),
      );
    },
  );
}

List<String> _activityLabels(List<AgentOperation> operations, L10n l10n) {
  final timestamps = [
    for (final operation in operations)
      formatDateWithYearAndTime(operation.createdAt, locale: l10n.localeName),
  ];
  final seen = <String>{};
  final repeated = timestamps.where((time) => !seen.add(time)).toSet();
  // Use the entry's position so even identical instants have distinct labels.
  // Undo preserves the order, and loading more only appends entries.
  return [
    for (final (index, timestamp) in timestamps.indexed)
      if (repeated.contains(timestamp))
        '#${index + 1} · $timestamp'
      else
        timestamp,
  ];
}

Future<void> _confirmRevoke(
  BuildContext context,
  CredentialsCubit cubit,
  String id,
  L10n l10n,
) async {
  final confirmed = await TenturaConfirmDialog.show(
    context: context,
    title: l10n.assistantGrantRevokeTitle,
    content: l10n.assistantGrantRevokeBody,
    confirmLabel: l10n.assistantGrantRevoke,
    cancelLabel: l10n.buttonCancel,
  );
  if (confirmed != true || !context.mounted) return;
  if (await cubit.revokeAgentGrant(id) &&
      context.mounted &&
      ModalRoute.isCurrentOf(context) == true) {
    Navigator.of(context).pop();
  }
}

String _scopeLabel(L10n l10n, String scope) => switch (scope) {
  'tentura.read' => l10n.assistantGrantScopeRead,
  'profile.write' => l10n.assistantGrantScopeProfile,
  'discussions.read' => l10n.assistantGrantScopeDiscussionsRead,
  'discussions.write' => l10n.assistantGrantScopeDiscussionsWrite,
  'people.write' => l10n.assistantGrantScopePeople,
  'field.write' => l10n.assistantGrantScopeField,
  'requests.write' => l10n.assistantGrantScopeRequests,
  'admission.write' => l10n.assistantGrantScopeAdmission,
  'trust.write' => l10n.assistantGrantScopeTrust,
  _ => scope,
};

String _confirmLabel(L10n l10n, AgentConfirmMode mode) => switch (mode) {
  AgentConfirmMode.negativeOnly => l10n.assistantGrantConfirmNegative,
  AgentConfirmMode.allOutward => l10n.assistantGrantConfirmAll,
  AgentConfirmMode.none => l10n.assistantGrantConfirmNone,
};

String _admissionLabel(L10n l10n, AgentAdmissionMode mode) => switch (mode) {
  AgentAdmissionMode.any => l10n.assistantGrantAdmissionAny,
  AgentAdmissionMode.knownOnly => l10n.assistantGrantAdmissionKnown,
  AgentAdmissionMode.off => l10n.assistantGrantAdmissionOff,
};
