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

/// Map banner for a Field with no account peers.
class ConstellationNoContactsBanner extends StatelessWidget {
  const ConstellationNoContactsBanner({super.key});

  static const bannerKey = Key('constellation.no_contacts');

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
        final hasPeopleWithoutAccounts = field.phantoms.isNotEmpty;
        void addPerson() =>
            unawaited(showConstellationAddPerson(context, cubit: cubit));

        final l10n = L10n.of(context)!;
        final tt = context.tt;
        return TenturaNotice.inset(
          key: bannerKey,
          title: hasPeopleWithoutAccounts
              ? l10n.constellationNoAccountsTitle
              : l10n.constellationNoContactsTitle,
          message: l10n.trustWidensReachHint,
          padding: EdgeInsetsDirectional.symmetric(
            horizontal: tt.screenHPadding,
            vertical: tt.rowGap,
          ),
          child: Wrap(
            spacing: tt.rowGap,
            children: [
              if (hasPeopleWithoutAccounts)
                FilledButton.tonal(
                  onPressed: () => unawaited(
                    GetIt.I<AppNavigator>().openPeopleWithoutAccounts(),
                  ),
                  child: Text(l10n.constellationInvitePeopleWithoutAccounts),
                ),
              if (cubit.phantomsEnabled)
                if (hasPeopleWithoutAccounts)
                  TextButton(
                    onPressed: addPerson,
                    child: Text(l10n.personCreateEntry),
                  )
                else
                  FilledButton.tonal(
                    onPressed: addPerson,
                    child: Text(l10n.personCreateEntry),
                  ),
            ],
          ),
        );
      },
    );
  }
}

/// List-view empty state for a field with nobody on it but the viewer.
class ConstellationNoContactsEmptyState extends StatelessWidget {
  const ConstellationNoContactsEmptyState({super.key});

  static const emptyKey = Key('constellation.text.no_contacts');

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final cubit = context.read<ConstellationCubit>();
    return TenturaEmptyState(
      key: emptyKey,
      icon: Icons.group_add_outlined,
      title: l10n.constellationNoContactsTitle,
      body: l10n.trustWidensReachHint,
      actionLabel: l10n.personCreateEntry,
      onAction: cubit.phantomsEnabled
          ? () => unawaited(showConstellationAddPerson(context, cubit: cubit))
          : null,
    );
  }
}
