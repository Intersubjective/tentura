import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../domain/entity/constellation_field.dart';
import '../bloc/constellation_cubit.dart';
import 'constellation_create_entry.dart';

/// True when the loaded field holds nobody but the viewer (#252).
///
/// The copy says only that the Field is empty: it does not claim the viewer
/// trusts nobody (one-way or blocked contacts can be absent from the Field).
bool constellationFieldHasNoContacts(
  ConstellationField field,
  String viewerId,
) => field.phantoms.isEmpty && field.peers.every((p) => p.id == viewerId);

/// People › Invitations, where a new invite link is made.
void _openInvitations() => unawaited(GetIt.I<AppNavigator>().openInvitations());

/// Map-surface banner for a field with nobody on it but the viewer (#252):
/// what is missing, why trust matters, and an invite.
class ConstellationNoContactsBanner extends StatelessWidget {
  const ConstellationNoContactsBanner({this.onInvite, super.key});

  static const bannerKey = Key('constellation.no_contacts');
  static const inviteKey = Key('constellation.no_contacts.invite');

  /// Defaults to opening People › Invitations.
  final VoidCallback? onInvite;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ConstellationCubit, ConstellationState>(
      buildWhen: (previous, current) =>
          previous.field != current.field ||
          previous.viewMode != current.viewMode ||
          previous.tagView != current.tagView,
      builder: (context, state) {
        final field = state.field;
        final cubit = context.read<ConstellationCubit>();
        if (field == null ||
            state.viewMode != ConstellationViewMode.map ||
            state.tagView != null ||
            field.peers.any((person) => person.id != cubit.viewerId)) {
          return const SizedBox.shrink();
        }
        final l10n = L10n.of(context)!;
        final tt = context.tt;
        final scheme = Theme.of(context).colorScheme;
        return Material(
          key: bannerKey,
          color: scheme.surfaceContainerHighest,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: tt.screenHPadding,
              vertical: tt.rowGap,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  field.phantoms.isEmpty
                      ? l10n.constellationNoContactsTitle
                      : l10n.constellationNoAccountsTitle,
                  style: TenturaText.titleSmall(scheme.onSurface),
                ),
                SizedBox(height: tt.tightGap),
                Text(
                  l10n.trustWidensReachHint,
                  style: TenturaText.bodySmall(scheme.onSurfaceVariant),
                ),
                SizedBox(height: tt.tightGap),
                Wrap(
                  spacing: tt.rowGap,
                  children: [
                    TextButton.icon(
                      key: inviteKey,
                      onPressed: onInvite ?? _openInvitations,
                      icon: const Icon(Icons.person_add_alt_1_outlined),
                      label: Text(l10n.emptyInviteSomeoneAction),
                    ),
                    if (cubit.phantomsEnabled)
                      TextButton(
                        onPressed: () => unawaited(
                          showConstellationAddPerson(context, cubit: cubit),
                        ),
                        child: Text(l10n.personCreateAction),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// List-view empty state for a field with nobody on it but the viewer.
class ConstellationNoContactsEmptyState extends StatelessWidget {
  const ConstellationNoContactsEmptyState({this.onInvite, super.key});

  static const emptyKey = Key('constellation.text.no_contacts');

  /// Defaults to opening People › Invitations.
  final VoidCallback? onInvite;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return TenturaEmptyState(
      key: emptyKey,
      icon: Icons.group_add_outlined,
      title: l10n.constellationNoContactsTitle,
      body: l10n.trustWidensReachHint,
      actionLabel: l10n.emptyInviteSomeoneAction,
      onAction: onInvite ?? _openInvitations,
    );
  }
}
