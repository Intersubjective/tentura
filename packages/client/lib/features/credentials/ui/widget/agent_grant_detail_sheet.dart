import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/agent_grant.dart';
import '../bloc/credentials_cubit.dart';

Future<void> showAgentGrantDetails(
  BuildContext context,
  CredentialsCubit cubit,
  AgentGrant initialGrant,
) async {
  final form = GlobalKey<FormState>();
  int? budget;

  await showTenturaAdaptiveSheet<void>(
    context: context,
    limitCompactHeight: true,
    showSnackBars: true,
    builder: (context) => BlocBuilder<CredentialsCubit, CredentialsState>(
      bloc: cubit,
      builder: (context, state) {
        final current = state.agentGrants
            ?.where((grant) => grant.id == initialGrant.id)
            .firstOrNull;
        final grant = current ?? initialGrant;
        final canEdit =
            current != null && !grant.revoked && !state.isUpdatingGrant;
        final scopes = {...initialGrant.scopes, ...grant.scopes};
        final l10n = L10n.of(context)!;
        final tt = context.tt;
        final theme = Theme.of(context);

        Future<void> saveBudget() async {
          final fields = form.currentState;
          if (fields == null || !fields.validate()) return;
          fields.save();
          if (await cubit.setGrantBudget(grant.id, budget) && context.mounted) {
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
            key: form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  grant.clientName ?? l10n.assistantGrantUnnamed,
                  style: theme.textTheme.titleLarge,
                ),
                if (scopes.isNotEmpty) ...[
                  TenturaSectionHeader(label: l10n.assistantGrantPermissions),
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
                TenturaSectionHeader(label: l10n.assistantGrantConfirmation),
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
                TenturaSectionHeader(label: l10n.assistantGrantAdmission),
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
                  key: ValueKey(grant.version),
                  initialValue: grant.policy.dailyOutwardBudget?.toString(),
                  onSaved: (value) =>
                      budget = int.tryParse(value?.trim() ?? '', radix: 10),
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
              ],
            ),
          ),
        );
      },
    ),
  );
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
