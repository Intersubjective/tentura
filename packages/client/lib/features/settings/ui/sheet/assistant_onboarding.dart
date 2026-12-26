import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/credentials/domain/entity/agent_grant.dart';
import 'package:tentura/features/credentials/domain/use_case/credentials_case.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/invite_genealogy/data/repository/invite_genealogy_repository.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/features/contacts/ui/widget/contact_import_sheet.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_create_sheet.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/message/common_messages.dart';
import 'package:tentura/ui/util/copy_text_to_clipboard.dart';

import '../bloc/assistant_onboarding_cubit.dart';
import '../bloc/settings_cubit.dart';

/// Local name the CLI files the connector under (a command token, not copy).
const _kMcpServerName = 'tentura';

enum _Assistant { claude, claudeCode, unlisted }

/// The skippable offer on Home. It stays out of the way of invite context and
/// of the Field: the caller passes [hidden] there, and it also hides itself
/// while anything is open above Home.
Widget assistantOnboardingBanner({required bool hidden}) => Builder(
  builder: (context) {
    if (hidden || !(ModalRoute.isCurrentOf(context) ?? true)) {
      return const SizedBox.shrink();
    }
    return BlocSelector<AuthCubit, AuthState, (bool, bool)>(
      bloc: GetIt.I<AuthCubit>(),
      selector: (auth) => (auth.isAuthenticated, auth.registeredThisSession),
      builder: (context, auth) {
        final (signedIn, registeredHere) = auth;
        if (!signedIn) return const SizedBox.shrink();
        final settings = GetIt.I.maybeGet<SettingsCubit>();
        if (settings == null) return const SizedBox.shrink();
        return BlocBuilder<SettingsCubit, SettingsState>(
          bloc: settings,
          buildWhen: (a, b) =>
              a.assistantConnectionHintDismissed !=
              b.assistantConnectionHintDismissed,
          builder: (context, settings) =>
              settings.assistantConnectionHintDismissed
              ? const SizedBox.shrink()
              : _offer(context, registeredHere: registeredHere),
        );
      },
    );
  },
);

Widget _offer(BuildContext context, {required bool registeredHere}) =>
    BlocProvider(
      create: (_) => AssistantOnboardingCubit(
        GetIt.I<CredentialsCase>(),
        registeredHere: registeredHere,
        accountCreatedAt: () async =>
            GetIt.I<ProfileCubit>().state.profile.joinedAt ??
            await _lineageCreatedAt(),
      ),
      child: BlocBuilder<AssistantOnboardingCubit, bool>(
        builder: (context, offered) {
          if (!offered) return const SizedBox.shrink();
          final l10n = L10n.of(context)!;
          final tt = context.tt;
          // In a short window (a phone on its side) the explanation gives way
          // to the page under the banner (#1597).
          final short = MediaQuery.sizeOf(context).height < 420;
          return Material(
            type: MaterialType.transparency,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: short
                    ? EdgeInsets.symmetric(
                        horizontal: tt.screenHPadding,
                        vertical: tt.tightGap,
                      )
                    : tt.cardPadding,
                child: TenturaNotice.card(
                  icon: Icons.group_add_outlined,
                  title: l10n.assistantOnboardingTitle,
                  message: short ? null : l10n.assistantOnboardingExplanation,
                  child: Wrap(
                    children: [
                      TenturaTextAction(
                        label: l10n.assistantOnboardingShowSteps,
                        inActionRow: true,
                        onPressed: () =>
                            unawaited(showAssistantOnboardingSheet(context)),
                      ),
                      TenturaTextAction(
                        label: l10n.assistantOnboardingLater,
                        inActionRow: true,
                        tone: TenturaTone.neutral,
                        onPressed: () => unawaited(
                          GetIt.I<SettingsCubit>()
                              .dismissAssistantConnectionHint(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );

/// Connection steps, the prompt to copy and the manual alternative. Opening
/// it neither dismisses the offer nor writes anything.
Future<void> showAssistantOnboardingSheet(BuildContext context) {
  final grants = GetIt.I.maybeGet<CredentialsCase>()?.fetchAgentGrants();
  final connectorUrl = serverAbsoluteUri('/mcp').toString();
  final guide = assistantConnectionHelpUri;
  _Assistant? selected;
  return showTenturaAdaptiveSheet<void>(
    context: context,
    showSnackBars: true,
    builder: (sheetContext) => StatefulBuilder(
      builder: (sheetContext, setSheetState) {
        final l10n = L10n.of(sheetContext)!;
        final tt = sheetContext.tt;
        Widget assistantTile(_Assistant assistant, String title) =>
            TenturaMenuTile(
              icon: Icons.smart_toy_outlined,
              title: title,
              opensPage: false,
              trailing: selected == assistant ? const Icon(Icons.check) : null,
              onTap: () => setSheetState(() => selected = assistant),
            );
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              TenturaSheetHeader(title: l10n.assistantOnboardingTitle),
              Padding(
                padding: tt.cardPadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: tt.sectionGap,
                  children: [
                    Text(
                      l10n.assistantOnboardingExplanation,
                      style: TenturaText.body(tt.textMuted),
                    ),
                    FutureBuilder<List<AgentGrant>>(
                      future: grants,
                      builder: (context, snapshot) {
                        final names = [
                          for (final grant
                              in snapshot.data ?? const <AgentGrant>[])
                            if (!grant.revoked)
                              grant.clientName ?? l10n.assistantGrantUnnamed,
                        ];
                        return names.isEmpty
                            ? const SizedBox.shrink()
                            : TenturaNotice.inset(
                                icon: Icons.check_circle_outline,
                                tone: TenturaTone.good,
                                message: l10n.assistantOnboardingConnected(
                                  names.join(', '),
                                ),
                              );
                      },
                    ),
                    TenturaMenuGroup(
                      title: l10n.assistantOnboardingChoose,
                      children: [
                        assistantTile(
                          _Assistant.claude,
                          l10n.assistantOnboardingClaude,
                        ),
                        assistantTile(
                          _Assistant.claudeCode,
                          l10n.assistantOnboardingClaudeCode,
                        ),
                        assistantTile(
                          _Assistant.unlisted,
                          l10n.assistantOnboardingUnlisted,
                        ),
                      ],
                    ),
                    if (selected case final assistant?)
                      TenturaInsetBox(
                        child: Text(
                          switch (assistant) {
                            _Assistant.claude =>
                              l10n.assistantOnboardingClaudeSteps(connectorUrl),
                            _Assistant.claudeCode =>
                              l10n.assistantOnboardingClaudeCodeSteps(
                                _kMcpServerName,
                                connectorUrl,
                              ),
                            _Assistant.unlisted =>
                              l10n.assistantOnboardingUnlistedGuidance,
                          },
                          style: TenturaText.body(tt.text),
                        ),
                      ),
                    TenturaInsetBox(
                      child: Text(
                        l10n.assistantOnboardingPrompt,
                        style: TenturaText.body(tt.text),
                      ),
                    ),
                    FilledButton(
                      onPressed: () => unawaited(_copyPrompt(l10n)),
                      child: Text(l10n.assistantOnboardingCopy),
                    ),
                    OutlinedButton(
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(_addPerson(context));
                      },
                      child: Text(l10n.assistantOnboardingManual),
                    ),
                    if (guide != null)
                      TenturaTextAction(
                        label: l10n.assistantConnectionGuide,
                        inActionRow: true,
                        onPressed: () => unawaited(
                          GetIt.I<PlatformRepositoryPort>().launchUserLink(
                            guide,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Future<void> _copyPrompt(L10n l10n) async {
  if (await copyTextToClipboard(l10n.assistantOnboardingPrompt)) {
    GetIt.I<UiEffectPort>().emit(const ShowMessage(ClipboardCopiedMessage()));
  }
}

/// The viewer's creation time as recorded on their own invite-lineage edge;
/// null for an account nobody invited.
Future<DateTime?> _lineageCreatedAt() async {
  final graph = await GetIt.I<InviteGenealogyRepository>()
      .fetchGenealogyBootstrap();
  for (final edge in graph.edges) {
    if (edge.descendantNodeKey == graph.viewerNodeKey) {
      return edge.descendantUserCreatedAt;
    }
  }
  return null;
}

/// The People screen's add-a-person form, without an assistant.
Future<void> _addPerson(BuildContext context) {
  final friendsCubit = GetIt.I<FriendsCubit>();
  final accountId = GetIt.I<ProfileCubit>().state.profile.id;
  final fieldAccess = PhantomFieldAccess.enabled;
  Future<void> refresh() async => fieldAccess?.refresh();
  return showAddPerson(
    context,
    position: null,
    onSaved: refresh,
    onImportContacts: (context) => showContactImportSheet(
      context,
      accountId: accountId,
      activePersonIds: () =>
          fieldAccess?.field?.phantoms.map((person) => person.id),
      namesOnMap: () => [
        for (final friend in friendsCubit.state.friends.values)
          friend.shownName,
        for (final person in fieldAccess?.field?.phantoms ?? const <Phantom>[])
          person.displayName,
      ],
      onImported: refresh,
    ),
  );
}
