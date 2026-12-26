import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_image.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';

import '../bloc/profile_shared_beacons_cubit.dart';

enum _SharedSection { together, forwarded }

class ProfileSharedBeaconsSliver extends StatefulWidget {
  const ProfileSharedBeaconsSliver({super.key});

  @override
  State<ProfileSharedBeaconsSliver> createState() =>
      _ProfileSharedBeaconsSliverState();
}

class _ProfileSharedBeaconsSliverState
    extends State<ProfileSharedBeaconsSliver> {
  static const _previewCount = 3;

  final _expanded = <_SharedSection>{};

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ProfileSharedBeaconsCubit, ProfileSharedBeaconsState>(
        builder: (context, state) {
          final data = state.data;
          final tt = context.tt;
          if (state.isLoading && data == null) {
            return SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(top: tt.cardGap),
                child: const LinearPiActive(),
              ),
            );
          }
          if (state.hasError ||
              data == null ||
              (data.coHelpOffered.isEmpty && data.forwarded.isEmpty)) {
            return const SliverToBoxAdapter(child: SizedBox.shrink());
          }

          final l10n = L10n.of(context)!;
          final together = data.coHelpOffered;
          final forwarded = data.forwarded;
          return SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: tt.screenHPadding,
                vertical: tt.sectionGap / 2,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (together.isNotEmpty)
                    _section(
                      context,
                      _SharedSection.together,
                      l10n.profileSharedBeaconsCoHelpOfferedSection,
                      together.length,
                      _activeFirst(together, (entry) => entry.beacon).map(
                        (entry) => _ForwardedBeaconCard(
                          beacon: entry.beacon,
                          reaction: TargetBeaconReaction.helpOffered,
                          note: entry.targetOfferHelpMessage,
                        ),
                      ),
                    ),
                  if (together.isNotEmpty && forwarded.isNotEmpty)
                    SizedBox(height: tt.sectionGap),
                  if (forwarded.isNotEmpty)
                    _section(
                      context,
                      _SharedSection.forwarded,
                      l10n.profileSharedBeaconsForwardedSection,
                      forwarded.length,
                      _activeFirst(forwarded, (entry) => entry.beacon).map(
                        (entry) => _ForwardedBeaconCard(
                          beacon: entry.beacon,
                          reaction: entry.reaction,
                          note: entry.note,
                          rejectionMessage: entry.recipientRejectionMessage,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );

  static Iterable<T> _activeFirst<T>(
    List<T> entries,
    Beacon Function(T) beacon,
  ) sync* {
    yield* entries.where((entry) => beacon(entry).status.isActiveSection);
    yield* entries.where((entry) => !beacon(entry).status.isActiveSection);
  }

  Widget _section(
    BuildContext context,
    _SharedSection section,
    String label,
    int count,
    Iterable<Widget> cards,
  ) {
    final tt = context.tt;
    final isExpanded = _expanded.contains(section);
    // The Request rows bring the card's side and bottom inset themselves.
    return TenturaTechCardStatic(
      padding: EdgeInsets.only(top: tt.cardPadding.top),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tt.cardPadding.left),
            child: Row(
              spacing: tt.iconTextGap,
              children: [
                Flexible(
                  child: Semantics(
                    container: true,
                    header: true,
                    child: Text(
                      label,
                      style: TenturaText.titleSmall(tt.text),
                    ),
                  ),
                ),
                TenturaCountBadge.neutral(count: count),
                if (count > _previewCount && !isExpanded) ...[
                  const Spacer(),
                  TenturaTextAction(
                    label: L10n.of(context)!.profileSharedSeeAll,
                    onPressed: () => setState(() => _expanded.add(section)),
                  ),
                ],
              ],
            ),
          ),
          for (final card in isExpanded ? cards : cards.take(_previewCount))
            card,
        ],
      ),
    );
  }
}

class _ForwardedBeaconCard extends StatelessWidget {
  const _ForwardedBeaconCard({
    required this.beacon,
    required this.reaction,
    required this.note,
    this.rejectionMessage = '',
  });

  final Beacon beacon;
  final TargetBeaconReaction reaction;
  final String note;
  final String rejectionMessage;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final quote = note.trim();
    return BeaconCardShell(
      muted: !beacon.status.isActiveSection,
      onTap: () => context.read<ScreenCubit>().showBeacon(beacon.id),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BeaconCardHeaderRow(
            beacon: beacon,
            titleStyle: TenturaText.cardTitle(tt.text),
            identitySize: beacon.hasPicture
                ? tt.thumbnailSize
                : tt.categoryTileSize,
            leading: beacon.hasPicture
                ? SizedBox.square(
                    dimension: tt.thumbnailSize,
                    child: BeaconImage(beacon: beacon),
                  )
                : null,
            menu: const SizedBox.shrink(),
          ),
          SizedBox(height: tt.tightGap),
          _ReactionRow(
            beacon: beacon,
            reaction: reaction,
            rejectionMessage: rejectionMessage,
          ),
          if (quote.isNotEmpty) ...[
            SizedBox(height: tt.cardGap),
            _ForwardNote(note: quote),
          ],
        ],
      ),
    );
  }
}

class _ForwardNote extends StatelessWidget {
  const _ForwardNote({required this.note});

  final String note;

  @override
  Widget build(BuildContext context) => TenturaInsetBox(
    child: Text(
      note,
      style: TenturaText.bodySmall(
        context.tt.textMuted,
      ).copyWith(fontStyle: FontStyle.italic),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class _ReactionRow extends StatelessWidget {
  const _ReactionRow({
    required this.beacon,
    required this.reaction,
    required this.rejectionMessage,
  });

  final Beacon beacon;
  final TargetBeaconReaction reaction;
  final String rejectionMessage;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final lifecycle = beacon.status.isActiveSection
        ? l10n.beaconsFilterActive
        : l10n.beaconsFilterClosed;
    final age = relativeOrDate(
      when: beacon.createdAt,
      now: DateTime.now(),
      l10n: l10n,
    );
    final detail = switch (reaction) {
      TargetBeaconReaction.helpOffered => (
        Icons.check_circle_outline,
        l10n.forwardReactionHelpOffered,
        tt.good,
      ),
      TargetBeaconReaction.onward => (
        Icons.forward_to_inbox,
        l10n.forwardReactionForwardedOnward,
        tt.textMuted,
      ),
      TargetBeaconReaction.watching => (
        Icons.visibility_outlined,
        l10n.forwardReactionWatching,
        tt.textMuted,
      ),
      TargetBeaconReaction.rejected => (
        Icons.block,
        rejectionMessage.trim().isNotEmpty
            ? l10n.myForwardDeclinedWithReason(rejectionMessage.trim())
            : l10n.myForwardDeclined,
        tt.danger,
      ),
      TargetBeaconReaction.none => null,
    };
    return Row(
      children: [
        if (detail case (final icon, _, final color)) ...[
          Icon(icon, size: tt.iconSize, color: color),
          SizedBox(width: tt.iconTextGap),
        ],
        Expanded(
          child: Text.rich(
            TextSpan(
              text: lifecycle,
              children: [
                if (detail case (_, final label, final color)) ...[
                  const TextSpan(text: ' · '),
                  TextSpan(text: label, style: TenturaText.meta(color)),
                ],
                TextSpan(text: ' · $age'),
              ],
            ),
            style: TenturaText.meta(tt.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
