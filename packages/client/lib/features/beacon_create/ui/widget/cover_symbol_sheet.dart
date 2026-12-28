import 'package:flutter/material.dart';

import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

import '../bloc/beacon_create_cubit.dart';

extension on CoverIcon {
  IconData get glyph => switch (this) {
    CoverIcon.gear => Icons.settings,
    CoverIcon.sparkle => Icons.auto_awesome,
    CoverIcon.sun => Icons.wb_sunny,
    CoverIcon.heart => Icons.favorite,
    CoverIcon.music => Icons.music_note,
  };

  String label(L10n l) => switch (this) {
    CoverIcon.gear => l.beaconCoverGear,
    CoverIcon.sparkle => l.beaconCoverSparkle,
    CoverIcon.sun => l.beaconCoverSun,
    CoverIcon.heart => l.beaconCoverHeart,
    CoverIcon.music => l.beaconCoverMusic,
  };
}

extension on CoverColor {
  TenturaTagSwatch swatch(BuildContext context) =>
      context.tagColors.swatchFor(switch (this) {
        CoverColor.blue => 5,
        CoverColor.green => 3,
        CoverColor.orange => 1,
        CoverColor.purple => 6,
        CoverColor.yellow => 2,
      });

  String label(L10n l) => switch (this) {
    CoverColor.blue => l.beaconCoverBlue,
    CoverColor.green => l.beaconCoverGreen,
    CoverColor.orange => l.beaconCoverOrange,
    CoverColor.purple => l.beaconCoverPurple,
    CoverColor.yellow => l.beaconCoverYellow,
  };
}

String? coverLabel(BeaconCreateState state, L10n l10n) {
  final labels = [?state.heroIcon?.label(l10n), ?state.heroColor?.label(l10n)];
  return labels.isEmpty ? null : labels.join(' · ');
}

ImageProvider<Object>? postPhoto(BeaconCreateState state) {
  for (final upload in state.postAttachments) {
    if (!upload.mimeType.toLowerCase().startsWith('image/')) continue;
    switch (upload) {
      case PickedRoomUpload(:final bytes):
        return MemoryImage(bytes);
      case SavedRoomUpload(:final imageUrl):
        if (imageUrl != null) return serverImageProvider(imageUrl);
    }
  }
  return null;
}

Widget coverPreview(BuildContext context, BeaconCreateState state) {
  final swatch = state.heroColor?.swatch(context);
  final scheme = Theme.of(context).colorScheme;
  return BeaconIdentityTile(
    key: const Key('BeaconCover.Preview'),
    beacon: state.coverPreview,
    attachment: postPhoto(state),
    placeholder: ColoredBox(
      color: swatch?.container ?? scheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          state.heroIcon?.glyph ?? Icons.campaign_outlined,
          color: swatch?.onContainer ?? scheme.onSurfaceVariant,
        ),
      ),
    ),
  );
}

/// Picks the fallback shown when the editor has no usable cover photo.
class CoverSymbolSheet extends StatelessWidget {
  const CoverSymbolSheet({super.key});

  static Future<void> show(
    BuildContext context, {
    required BeaconCreateCubit cubit,
  }) => showTenturaAdaptiveSheet<void>(
    context: context,
    useBottomSafeArea: true,
    builder: (_) =>
        BlocProvider.value(value: cubit, child: const CoverSymbolSheet()),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<BeaconCreateCubit>();
    final state = context.watch<BeaconCreateCubit>().state;
    return TenturaSheetBody.form(
      header: TenturaSheetHeader(title: l10n.beaconCoverSymbolSheetTitle),
      footer: TenturaSheetActions(
        cancelLabel: l10n.beaconCoverReset,
        onCancel: () => cubit.setCover(icon: null, color: null),
        primaryLabel: l10n.beaconCoverDone,
        onPrimary: () => Navigator.of(context).pop(),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: coverPreview(context, state)),
          Text(l10n.beaconCoverIcon, style: TenturaText.bodyMedium(tt.text)),
          Wrap(
            spacing: tt.tightGap,
            children: [
              for (final icon in CoverIcon.values)
                _choice(
                  context,
                  icon.label(l10n),
                  icon == state.heroIcon,
                  Icon(icon.glyph),
                  () => cubit.setCover(icon: icon, color: state.heroColor),
                ),
            ],
          ),
          SizedBox(height: tt.rowGap),
          Text(l10n.beaconCoverColor, style: TenturaText.bodyMedium(tt.text)),
          Wrap(
            spacing: tt.tightGap,
            children: [
              for (final color in CoverColor.values)
                _choice(
                  context,
                  color.label(l10n),
                  color == state.heroColor,
                  Icon(Icons.circle, color: color.swatch(context).accent),
                  () => cubit.setCover(icon: state.heroIcon, color: color),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _choice(
    BuildContext context,
    String name,
    bool selected,
    Widget icon,
    VoidCallback choose,
  ) => MergeSemantics(
    child: Semantics(
      label: name,
      selected: selected,
      child: Tooltip(
        message: name,
        excludeFromSemantics: true,
        child: IconButton.filledTonal(
          style: IconButton.styleFrom(
            minimumSize: const Size.square(kMinInteractiveDimension),
            visualDensity: VisualDensity.standard,
            side: selected ? BorderSide(color: context.tt.text) : null,
          ),
          onPressed: choose,
          icon: icon,
        ),
      ),
    ),
  );
}
