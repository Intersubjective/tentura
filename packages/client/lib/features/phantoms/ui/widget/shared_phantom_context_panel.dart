import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/phantom.dart';
import 'shared_phantom_field_actions.dart';

class SharedPhantomContextPanel extends StatelessWidget {
  const SharedPhantomContextPanel({
    required this.person,
    required this.cubit,
    required this.onChanged,
    required this.onClose,
    super.key,
  });

  final SharedPhantom person;
  final ConstellationCubit cubit;
  final Future<void> Function() onChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final ownerNames = [
      person.owner.displayName,
      for (final owner in person.additionalVisibleOwners) owner.displayName,
    ].join(', ');
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(tt.cardRadius),
      child: SingleChildScrollView(
        padding: tt.cardPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    person.displayName,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: l10n.buttonClose,
                  onPressed: onClose,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            TenturaStatusText(l10n.constellationPhantomStatus, maxLines: null),
            TenturaStatusText(
              l10n.sharedPlaceholderAttribution(
                ownerNames,
                person.otherOwnerCount,
              ),
              maxLines: null,
            ),
            SizedBox(height: tt.sectionGap),
            OutlinedButton(
              onPressed: () => context.read<ScreenCubit>().showComplaint(
                person.id,
              ),
              child: Text(l10n.sharedPlaceholderReport),
            ),
            OutlinedButton(
              onPressed: () async {
                await hideSharedPhantomFromField(
                  context,
                  cubit: cubit,
                  person: person,
                  onChanged: onChanged,
                  onClose: onClose,
                );
              },
              child: Text(l10n.constellationHideFromField),
            ),
          ],
        ),
      ),
    );
  }
}
