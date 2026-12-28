import 'dart:async' show unawaited;

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/beacon_create_cubit.dart';
import 'cover_symbol_sheet.dart';

/// Shared Request and Post cover preview and editor actions.
class CoverBlock extends StatelessWidget {
  const CoverBlock({super.key});

  static bool changed(BeaconCreateState p, BeaconCreateState c) =>
      p.images != c.images ||
      p.coverKey != c.coverKey ||
      p.coverThumb != c.coverThumb ||
      p.postAttachments != c.postAttachments ||
      p.heroIcon != c.heroIcon ||
      p.heroColor != c.heroColor;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<BeaconCreateCubit>();
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    void edit() => unawaited(CoverSymbolSheet.show(context, cubit: cubit));
    void pick() => unawaited(cubit.pickCoverPhoto());

    return BlocBuilder<BeaconCreateCubit, BeaconCreateState>(
      bloc: cubit,
      buildWhen: changed,
      builder: (context, state) {
        final canPick = cubit.kind != BeaconKind.post && !state.isPostBud;
        final hasPhoto = state.images.isNotEmpty || postPhoto(state) != null;
        return Row(
          children: [
            Semantics(
              identifier: 'BeaconCover.Preview',
              button: true,
              label: canPick
                  ? l10n.beaconCoverPreviewSemantics
                  : l10n.beaconCoverSymbolSheetTitle,
              child: InkWell(
                onTap: canPick ? pick : edit,
                borderRadius: BorderRadius.circular(tt.buttonRadius),
                child: coverPreview(context, state),
              ),
            ),
            SizedBox(width: tt.avatarTextGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    cubit.kind == BeaconKind.post
                        ? l10n.beaconCreateCoverRow
                        : l10n.beaconCoverTitle,
                    style: TenturaText.bodyMedium(tt.text),
                  ),
                  SizedBox(height: tt.tightGap),
                  Text(
                    hasPhoto
                        ? l10n.beaconCoverStatusPhoto
                        : coverLabel(state, l10n) ??
                              l10n.beaconCoverStatusAddCover,
                    style: TenturaText.bodySmall(tt.textMuted),
                  ),
                ],
              ),
            ),
            SizedBox(width: tt.tightGap),
            if (canPick)
              IconButton.outlined(
                key: const Key('BeaconCover.SourcePhoto'),
                tooltip: l10n.beaconCoverSourcePhoto,
                onPressed: pick,
                icon: const Icon(Icons.photo_outlined),
              ),
            IconButton.outlined(
              key: const Key('BeaconCover.SourceSymbol'),
              tooltip: l10n.beaconCoverSymbolSheetTitle,
              onPressed: edit,
              icon: const Icon(Icons.palette_outlined),
            ),
          ],
        );
      },
    );
  }
}
