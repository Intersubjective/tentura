import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/availability_line.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';

/// Your own pause, shown in Home navigation chrome (#267):
/// "Paused until `<date>`" while you are not taking new requests; tapping it
/// offers to resume. Nothing at all while you are open or only limited.
class OwnPausedChip extends StatelessWidget {
  const OwnPausedChip({
    this.profileCubit,
    this.clock,
    this.iconOnly = false,
    this.dense = false,
    super.key,
  });

  /// Keep the short date in its own bounded slot beside the toolbar contents.
  static Widget? compactToolbar(BuildContext context) =>
      context.windowClass == WindowClass.compact
      ? ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.4,
          ),
          child: const OwnPausedChip(dense: true),
        )
      : null;

  static const chipKey = Key('own-paused-chip');

  /// Defaults to the global [ProfileCubit] when registered.
  final ProfileCubit? profileCubit;

  /// Test-only clock for "today".
  final DateTime Function()? clock;

  /// A pause glyph with the label as its tooltip, for a collapsed rail.
  final bool iconOnly;

  /// For a phone's top bar (#267): the pause glyph over the short date
  /// ("Nov 2", «2 нояб.»), about one icon wide so the screen title keeps its
  /// room; the full label is its tooltip and screen-reader label.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final cubit =
        profileCubit ??
        (GetIt.I.isRegistered<ProfileCubit>() ? GetIt.I<ProfileCubit>() : null);
    if (cubit == null) return const SizedBox.shrink();
    return BlocBuilder<ProfileCubit, ProfileState>(
      bloc: cubit,
      buildWhen: (p, c) => p.profile.availability != c.profile.availability,
      builder: (context, state) {
        final availability = state.profile.availability;
        final todayUtc = availabilityTodayUtc(clock);
        final resumeOn = availability.resumeOn;
        if (resumeOn == null ||
            availability.effectiveOn(todayUtc) != AvailabilityView.paused) {
          return const SizedBox.shrink();
        }
        final l10n = L10n.of(context)!;
        final label = l10n.availabilityPausedChip(
          availabilityWhenLabel(l10n, resumeOn, todayUtc),
        );
        void onPressed() => unawaited(_confirmResume(context, cubit));
        if (iconOnly) {
          return IconButton(
            key: chipKey,
            tooltip: label,
            onPressed: onPressed,
            icon: const Icon(Icons.pause_circle_outline),
          );
        }
        if (dense) {
          final scheme = Theme.of(context).colorScheme;
          final color = scheme.onSurfaceVariant;
          const radius = BorderRadius.all(
            Radius.circular(TenturaRadii.cardDense),
          );
          return Tooltip(
            message: label,
            excludeFromSemantics: true,
            child: Semantics(
              container: true,
              button: true,
              label: label,
              excludeSemantics: true,
              child: InkWell(
                key: chipKey,
                onTap: onPressed,
                customBorder: const RoundedRectangleBorder(
                  borderRadius: radius,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: kMinInteractiveDimension,
                    minHeight: kMinInteractiveDimension,
                  ),
                  child: Center(
                    widthFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: context.tt.outlineVariant),
                        borderRadius: radius,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: TenturaSpacing.iconText,
                          vertical: TenturaSpacing.tight,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.pause_circle_outline,
                              size: 16,
                              color: color,
                            ),
                            Text(
                              availabilityWhenShortLabel(
                                l10n,
                                resumeOn,
                                todayUtc,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TenturaText.labelSmall(color),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        return ActionChip(
          key: chipKey,
          avatar: const Icon(Icons.pause_circle_outline),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          onPressed: onPressed,
        );
      },
    );
  }

  static Future<void> _confirmResume(
    BuildContext context,
    ProfileCubit cubit,
  ) async {
    if (cubit.isAvailabilityResumeInFlight) return;
    final l10n = L10n.of(context)!;
    final confirmed = await TenturaConfirmDialog.show(
      context: context,
      title: l10n.availabilityResumeConfirmTitle,
      content: l10n.availabilityResumeConfirmBody,
      confirmLabel: l10n.availabilityResumeNow,
      cancelLabel: l10n.buttonCancel,
    );
    if (confirmed ?? false) await cubit.resumeAvailability();
  }
}
