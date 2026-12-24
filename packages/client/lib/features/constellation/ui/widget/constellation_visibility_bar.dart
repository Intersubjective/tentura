import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import '../../domain/constellation_visibility.dart';
import '../bloc/constellation_cubit.dart';

/// One row of on/off chips above the field (#645): all Requests, all Posts,
/// and all people of each trust degree, each with how many the field holds.
/// They apply to the map and the list alike, hide pinned objects too (the
/// pins are kept), and are kept per viewer on this device.
class ConstellationVisibilityBar extends StatelessWidget {
  const ConstellationVisibilityBar({this.leading, super.key});

  /// On phones arranging actions share the scroll strip, so lifting a tag
  /// never adds a row and moves the map out from under the pointer.
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ConstellationCubit, ConstellationState>(
      buildWhen: (previous, current) =>
          previous.visibility != current.visibility ||
          previous.composition != current.composition ||
          previous.field != current.field,
      builder: (context, state) {
        final cubit = context.read<ConstellationCubit>();
        final counts = cubit.visibilityCounts;
        if (counts == null) {
          return leading ?? const SizedBox.shrink();
        }
        final visibleTotal =
            counts.requests +
            counts.posts +
            counts.phantoms +
            counts.people.values.fold<int>(0, (sum, n) => sum + n);
        if (visibleTotal == 0) {
          return leading ?? const SizedBox.shrink();
        }
        final l10n = L10n.of(context)!;
        final tt = context.tt;
        final theme = Theme.of(context);
        final visibility = state.visibility;
        Widget chip({
          required String key,
          required String label,
          required String hint,
          required int count,
          required bool shown,
          required ConstellationVisibility Function(bool shown) next,
        }) => Tooltip(
          message: hint,
          child: Semantics(
            hint: hint,
            child: FilterChip(
              key: Key('constellation.show.$key'),
              // Keep the 32 dp visual pill separate from the padded target.
              padding: EdgeInsetsDirectional.symmetric(
                horizontal: tt.iconTextGap,
              ),
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  SizedBox(width: tt.tightGap),
                  Text(
                    '$count',
                    key: Key('constellation.show.$key.count'),
                    style: TenturaText.withTabular(
                      TenturaText.labelMedium(tt.textMuted),
                    ),
                  ),
                ],
              ),
              selected: shown,
              onSelected: (value) {
                cubit.setVisibility(next(value));
              },
            ),
          ),
        );

        final chips = [
          chip(
            key: 'requests',
            label: l10n.constellationShowRequests,
            hint: l10n.constellationShowRequestsHint,
            count: counts.requests,
            shown: visibility.requests,
            next: (shown) => visibility.copyWith(requests: shown),
          ),
          chip(
            key: 'posts',
            label: l10n.constellationShowPosts,
            hint: l10n.constellationShowPostsHint,
            count: counts.posts,
            shown: visibility.posts,
            next: (shown) => visibility.copyWith(posts: shown),
          ),
          if (counts.phantoms > 0)
            chip(
              key: 'phantoms',
              label: l10n.constellationShowPhantoms,
              hint: l10n.constellationShowPhantomsHint,
              count: counts.phantoms,
              shown: visibility.phantoms,
              next: (shown) => visibility.copyWith(phantoms: shown),
            ),
          for (final degree in ConstellationTrustDegree.values)
            chip(
              key: 'degree.${degree.name}',
              label: switch (degree) {
                ConstellationTrustDegree.first =>
                  l10n.constellationShowDegreeFirst,
                ConstellationTrustDegree.second =>
                  l10n.constellationShowDegreeSecond,
                ConstellationTrustDegree.further =>
                  l10n.constellationShowDegreeFurther,
              },
              hint: switch (degree) {
                ConstellationTrustDegree.first =>
                  l10n.constellationShowDegreeFirstHint,
                ConstellationTrustDegree.second =>
                  l10n.constellationShowDegreeSecondHint,
                ConstellationTrustDegree.further =>
                  l10n.constellationShowDegreeFurtherHint,
              },
              count: counts.people[degree] ?? 0,
              shown: visibility.showsDegree(degree),
              next: (shown) => visibility.withDegree(degree, shown: shown),
            ),
        ];

        return Material(
          color: theme.colorScheme.surface,
          child: Semantics(
            container: true,
            label: l10n.constellationShowSection,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: tt.screenHPadding,
                vertical: tt.tightGap,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // Fit two complete chips instead of clipping the next target.
                  final width = context.windowClass == WindowClass.compact
                      ? (constraints.maxWidth - tt.tightGap) / 2
                      : null;
                  return TenturaEdgeFadedRow(
                    color: theme.colorScheme.surface,
                    child: SingleChildScrollView(
                      key: const Key('constellation.show'),
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        spacing: tt.tightGap,
                        children: [
                          if (leading case final actions?)
                            SizedBox(
                              width: constraints.maxWidth,
                              child: _RevealOnFocus(child: actions),
                            ),
                          for (final chip in chips)
                            SizedBox(width: width, child: chip),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Reveals each newly focused action, including moves between actions while
/// this group already has focus. Tab's default reveal only scrolls in the
/// traversal direction, but the strip may have been scrolled the other way.
class _RevealOnFocus extends StatefulWidget {
  const _RevealOnFocus({required this.child});

  final Widget child;

  @override
  State<_RevealOnFocus> createState() => _RevealOnFocusState();
}

class _RevealOnFocusState extends State<_RevealOnFocus> {
  final _group = FocusNode(canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_revealFocusedAction);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_revealFocusedAction);
    _group.dispose();
    super.dispose();
  }

  void _revealFocusedAction() {
    if (!_group.hasFocus) return;
    final stop = FocusManager.instance.primaryFocus?.context;
    if (stop == null || !stop.mounted) return;
    // Reveal whichever edge is clipped without moving an already visible stop.
    for (final policy in const [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      Scrollable.ensureVisible(stop, alignmentPolicy: policy);
    }
  }

  @override
  Widget build(BuildContext context) => Focus.withExternalFocusNode(
    focusNode: _group,
    child: widget.child,
  );
}
