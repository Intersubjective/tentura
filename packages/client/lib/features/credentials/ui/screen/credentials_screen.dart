import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/dialog/show_seed_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/accordion_expansion.dart';

import '../../domain/entity/agent_grant.dart';
import '../../domain/entity/credential_entity.dart';
import '../../domain/entity/credential_types.dart';
import '../../domain/entity/web_link_provider.dart';
import '../bloc/credentials_cubit.dart';
import '../widget/agent_grant_detail_sheet.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';

@RoutePage()
class CredentialsScreen extends StatefulWidget implements AutoRouteWrapper {
  static String formatTimestamp(
    DateTime when, {
    required DateTime now,
    required L10n l10n,
  }) => relativeOrDate(
    when: when,
    now: now,
    l10n: l10n,
    style: RelativeTimeStyle.ago,
    dayBasis: RelativeDayBasis.calendarWithElapsedCutoff,
    dateShape: (local) => formatDateWithYear(local, locale: l10n.localeName),
  );

  const CredentialsScreen({
    @QueryParam(kQueryCredentialLinked) this.linked,
    super.key,
  });

  final String? linked;

  @override
  Widget wrappedRoute(BuildContext context) => BlocProvider(
    create: (_) => GetIt.I<CredentialsCubit>(),
    child: this,
  );

  @override
  State<CredentialsScreen> createState() => _CredentialsScreenState();
}

class _CredentialsScreenState extends State<CredentialsScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _handleLinkedQuery());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(context.read<CredentialsCubit>().fetch());
    }
  }

  void _handleLinkedQuery() {
    final linked = widget.linked?.trim();
    if (linked == null || linked.isEmpty || !mounted) return;
    final cubit = context.read<CredentialsCubit>();
    if (linked == 'conflict' || linked == 'error') {
      final l10n = L10n.of(context)!;
      showSnackBar(
        context,
        isError: true,
        text: linked == 'conflict'
            ? l10n.credentialLinkConflict
            : l10n.credentialLinkFailed,
      );
      return;
    }
    cubit.notifyLinkedFromRedirect(linked);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    return HomeRailFrame(
      selectedTab: HomeTab.me,
      child: Scaffold(
        appBar: TenturaTopBar.of(
          context,
          leading: const AutoLeadingWithFallback(fallbackPath: kPathSettings),
          title: Text(l10n.signInsAndAccess),
          progress: BlocSelector<CredentialsCubit, CredentialsState, bool>(
            selector: (state) => state.isLoading,
            builder: TenturaTopBar.loadingBar,
          ),
        ),
        body: SafeArea(
          child: BlocBuilder<CredentialsCubit, CredentialsState>(
            builder: (context, state) {
              return TenturaContentColumn(
                child: RefreshIndicator.adaptive(
                  onRefresh: () => context.read<CredentialsCubit>().fetch(),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      tt.screenHPadding,
                      tt.rowGap,
                      tt.screenHPadding,
                      tt.sectionGap,
                    ),
                    children: _sections(context, l10n, theme, state),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// Existing sign-in methods, available methods, then assistant access.
  List<Widget> _sections(
    BuildContext context,
    L10n l10n,
    ThemeData theme,
    CredentialsState state,
  ) {
    final tt = context.tt;
    final onlyOne = state.credentials.length == 1;
    return [
      TenturaAnimatedHeight(
        child: state.credentials.isEmpty
            ? state.isLoading
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: EdgeInsets.all(tt.screenHPadding),
                      child: Text(
                        l10n.signInMethodsEmpty,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                    )
            : TenturaMenuGroup.section(
                title: l10n.signInMethodsYours,
                children: [
                  for (final credential in state.credentials)
                    TenturaMenuTile(
                      icon: _iconForType(credential.type),
                      title: _typeLabel(l10n, credential.type),
                      subtitle: _subtitle(context, l10n, credential),
                      opensPage: false,
                      enabled: true,
                      // Removing the last method would lock the account.
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: onlyOne
                            ? l10n.signInMethodsLastOne
                            : l10n.buttonRemove,
                        onPressed: state.isLoading || onlyOne
                            ? null
                            : () => _confirmRemove(context, l10n, credential),
                      ),
                    ),
                ],
              ),
      ),
      if (state.showAddSection) ...[
        TenturaMenuGroup.section(
          title: l10n.addSignInMethod,
          children: [
            if (state.canAddGoogle)
              TenturaMenuTile(
                icon: Icons.g_mobiledata,
                title: l10n.credentialGoogle,
                trailing: Icon(Icons.add, color: tt.info),
                onTap: state.isLoading ? null : () => _linkGoogle(context),
              ),
            if (state.canAddTelegram)
              TenturaMenuTile(
                icon: _iconForType(CredentialTypes.oidcTelegram),
                title: l10n.credentialTelegram,
                trailing: Icon(Icons.add, color: tt.info),
                onTap: state.isLoading
                    ? null
                    : () => context.read<CredentialsCubit>().linkWeb(
                        WebLinkProvider.telegram,
                      ),
              ),
            if (state.canAddEmail)
              TenturaMenuTile(
                icon: Icons.mail_outline,
                title: l10n.credentialEmail,
                trailing: Icon(Icons.add, color: tt.info),
                onTap: state.isLoading ? null : () => _linkEmail(context, l10n),
              ),
            if (state.canAddRecoverySeed)
              TenturaMenuTile(
                // Not the device-key glyph: a recovery seed is a different
                // thing to have.
                icon: Icons.password_outlined,
                title: l10n.credentialRecoverySeed,
                trailing: Icon(Icons.add, color: tt.info),
                onTap: state.isLoading ? null : () => _linkSeed(context),
              ),
          ],
        ),
      ],
      if (state.agentGrants case final grants?)
        _assistantSection(context, l10n, grants),
    ];
  }

  Widget _assistantSection(
    BuildContext context,
    L10n l10n,
    List<AgentGrant> grants,
  ) {
    final active = grants.where((grant) => !grant.revoked).toList();
    final revoked = grants.where((grant) => grant.revoked).toList();
    final connectorUrl = serverAbsoluteUri('/mcp').toString();
    final guide = assistantConnectionHelpUri;
    final cubit = context.read<CredentialsCubit>();
    return TenturaMenuGroup.section(
      title: l10n.connectedAssistants,
      children: [
        if (active.isEmpty)
          TenturaEmptyState(
            icon: Icons.link,
            title: l10n.assistantGrantEmpty,
            body: l10n.assistantGrantConnect(connectorUrl),
            actionLabel: l10n.copyToClipboard,
            onAction: () =>
                unawaited(cubit.copyAssistantConnector(connectorUrl)),
            secondaryActionLabel: guide == null
                ? null
                : l10n.assistantConnectionGuide,
            onSecondaryAction: guide == null
                ? null
                : () => unawaited(cubit.openAssistantGuide(guide)),
          ),
        for (final grant in active) _assistantTile(context, l10n, grant),
        if (revoked.isNotEmpty)
          AccordionExpansionTile(
            id: 'revoked-assistant-access',
            maintainState: false,
            title: Text(l10n.assistantGrantRevoked),
            children: [
              for (final grant in revoked) _assistantTile(context, l10n, grant),
            ],
          ),
      ],
    );
  }

  Widget _assistantTile(
    BuildContext context,
    L10n l10n,
    AgentGrant grant,
  ) {
    final used = grant.lastUsedAt;
    return TenturaMenuTile(
      icon: Icons.smart_toy_outlined,
      title: grant.clientName ?? l10n.assistantGrantUnnamed,
      subtitle: [
        if (grant.verified)
          l10n.assistantGrantVerified
        else
          l10n.assistantGrantUnverified,
        if (used != null) _activityTime(l10n, used),
      ].join(' · '),
      detail: l10n.assistantGrantPreapprovalCount(grant.preapprovalCount),
      onTap: () => showAgentGrantDetails(
        context,
        context.read<CredentialsCubit>(),
        grant,
      ),
    );
  }

  Future<void> _linkGoogle(BuildContext context) async {
    final cubit = context.read<CredentialsCubit>();
    if (cubit.state.isWeb) {
      await cubit.linkWeb(WebLinkProvider.google);
    } else {
      await cubit.linkGoogleNative();
    }
  }

  Future<void> _linkEmail(BuildContext context, L10n l10n) async {
    final controller = TextEditingController();
    final email = await showTenturaAdaptiveSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final tt = sheetContext.tt;
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final isDirty = controller.text.trim().isNotEmpty;
            return TenturaSheetDismissGuard(
              isDirty: isDirty,
              child: Padding(
                padding: EdgeInsets.only(
                  left: tt.screenHPadding,
                  right: tt.screenHPadding,
                  top: tt.sectionGap,
                  bottom:
                      MediaQuery.viewInsetsOf(sheetContext).bottom +
                      tt.sectionGap,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l10n.linkEmailTitle,
                      style: Theme.of(sheetContext).textTheme.titleMedium,
                    ),
                    SizedBox(height: tt.rowGap),
                    TextField(
                      controller: controller,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      decoration: InputDecoration(hintText: l10n.linkEmailHint),
                      onChanged: (_) => setSheetState(() {}),
                    ),
                    SizedBox(height: tt.sectionGap),
                    FilledButton(
                      onPressed: () =>
                          Navigator.of(sheetContext).pop(controller.text),
                      child: Text(l10n.linkEmailSend),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    controller.dispose();
    if (email == null || email.trim().isEmpty || !context.mounted) return;
    await context.read<CredentialsCubit>().startEmailLink(email);
  }

  /// The seed dialog itself explains the seed and holds the "I saved it"
  /// step, so nothing follows it here.
  ///
  /// With a seed already on the account, ask first: every confirmed tap makes
  /// one more, separate seed (#467), and nothing is minted on Cancel.
  Future<void> _linkSeed(BuildContext context) async {
    final cubit = context.read<CredentialsCubit>();
    if (cubit.state.credentials.hasType(CredentialTypes.ed25519Device)) {
      final l10n = L10n.of(context)!;
      final confirmed = await TenturaConfirmDialog.show(
        context: context,
        title: l10n.recoverySeedAnotherTitle,
        content: l10n.recoverySeedAnotherBody,
        confirmLabel: l10n.recoverySeedAnotherConfirm,
        cancelLabel: l10n.buttonCancel,
      );
      if (!(confirmed ?? false) || !context.mounted) return;
    }
    final seed = await cubit.linkRecoverySeed();
    if (seed == null || !context.mounted) return;
    await ShowSeedDialog.show(context, seed: seed);
  }

  Future<void> _confirmRemove(
    BuildContext context,
    L10n l10n,
    CredentialEntity credential,
  ) async {
    final confirmed = await TenturaConfirmDialog.show(
      context: context,
      title: l10n.removeCredentialTitle,
      content: l10n.removeCredentialBody,
      confirmLabel: l10n.buttonRemove,
      cancelLabel: l10n.buttonCancel,
    );
    if ((confirmed ?? false) && context.mounted) {
      await context.read<CredentialsCubit>().remove(credential.id);
    }
  }

  IconData _iconForType(String type) => switch (type) {
    CredentialTypes.ed25519Device => Icons.vpn_key_outlined,
    CredentialTypes.oidcGoogle => Icons.g_mobiledata,
    CredentialTypes.oidcTelegram => Icons.send_outlined,
    CredentialTypes.emailOtp => Icons.mail_outline,
    _ => Icons.key_outlined,
  };

  String _typeLabel(L10n l10n, String type) => switch (type) {
    CredentialTypes.ed25519Device => l10n.credentialRecoverySeed,
    CredentialTypes.oidcGoogle => l10n.credentialGoogle,
    CredentialTypes.oidcTelegram => l10n.credentialTelegram,
    CredentialTypes.emailOtp => l10n.credentialEmail,
    _ => type,
  };

  String _subtitle(
    BuildContext context,
    L10n l10n,
    CredentialEntity credential,
  ) {
    // Key hashes are shortened; an email address is shown whole — cut to 16
    // characters it read "elena-ux@test.te…" on a 650 dp row.
    final identifier =
        credential.type != CredentialTypes.emailOtp &&
            credential.identifier.length > 16
        ? '${credential.identifier.substring(0, 16)}…'
        : credential.identifier;
    // #467: a device key also names the device/browser it was added on.
    final label = credential.deviceLabel;
    // A numeric Telegram id means nothing to its owner; the @username does.
    final head = label == null
        ? identifier
        : credential.type == CredentialTypes.oidcTelegram
        ? label
        : '$label · $identifier';
    final created = credential.createdAt;
    if (created == null) return head;
    return '$head · ${_activityTime(l10n, created)}';
  }

  String _activityTime(L10n l10n, DateTime at) {
    return CredentialsScreen.formatTimestamp(
      at,
      now: DateTime.now(),
      l10n: l10n,
    );
  }
}
