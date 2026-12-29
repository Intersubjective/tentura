import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/ui/widget/coordination_participant_lookup.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

import 'room_poll_rating_bar.dart';

class RoomPollCard extends StatefulWidget {
  const RoomPollCard({
    required this.poll,
    this.onVote,
    this.participants = const [],
    this.isAuthor = false,
    this.isClosed = false,
    super.key,
  });

  final RoomPollData poll;

  /// Null when the viewer cannot vote; show read-only results instead.
  final void Function(List<String> variantIds, {int? score})? onVote;

  /// Room participants used to resolve voter display names.
  final List<BeaconParticipant> participants;

  /// Whether the viewer authored the poll. The author sees the results
  /// (percentages, counts, averages) even before voting themselves.
  final bool isAuthor;

  /// Whether the poll is closed because its Request is final (read-only).
  /// A closed poll shows its results to everyone, voted or not, with no
  /// vote controls (#609).
  final bool isClosed;

  @override
  State<RoomPollCard> createState() => _RoomPollCardState();
}

class _RoomPollCardState extends State<RoomPollCard> {
  static const _kVoterAvatarSize = 18.0;
  static const _kMaxShownVoterAvatars = 8;

  // For multiple: currently selected variant IDs (pending submit)
  late Set<String> _pendingMultiple;

  // Overrides only: a null override clears a previously submitted score.
  final _pendingRange = <String, int?>{};

  // Whether we're showing the edit view again after revote
  bool _revoting = false;

  @override
  void initState() {
    super.initState();
    _pendingMultiple = widget.poll.myVariantIds.toSet();
  }

  bool get _isReadOnly => widget.isClosed || widget.onVote == null;

  bool get _isVoted => _isReadOnly || (!_revoting && widget.poll.hasVoted);

  void _submitVote(List<String> variantIds, {int? score}) {
    setState(() => _revoting = false);
    widget.onVote?.call(variantIds, score: score);
  }

  Widget _buildSingleUnvoted(
    BuildContext context,
    ThemeData theme,
    RoomPollVariant v,
  ) => InkWell(
    onTap: () => _submitVote([v.id]),
    borderRadius: BorderRadius.circular(context.tt.buttonRadius),
    child: Padding(
      padding: EdgeInsets.symmetric(
        vertical: context.tt.tightGap * 2,
        horizontal: context.tt.tightGap * 2,
      ),
      child: Row(
        children: [
          Icon(
            Icons.radio_button_unchecked,
            size: 20,
            color: theme.colorScheme.primary,
          ),
          SizedBox(width: context.tt.rowGap),
          Expanded(child: _buildVariantLabel(context, theme, v)),
        ],
      ),
    ),
  );

  Widget _buildMultipleUnvoted(
    BuildContext context,
    ThemeData theme,
    RoomPollVariant v,
  ) => InkWell(
    onTap: () => setState(() {
      if (_pendingMultiple.contains(v.id)) {
        _pendingMultiple.remove(v.id);
      } else {
        _pendingMultiple.add(v.id);
      }
    }),
    borderRadius: BorderRadius.circular(context.tt.buttonRadius),
    child: Padding(
      padding: EdgeInsets.symmetric(
        vertical: context.tt.tightGap * 2,
        horizontal: context.tt.tightGap * 2,
      ),
      child: Row(
        children: [
          Icon(
            _pendingMultiple.contains(v.id)
                ? Icons.check_box
                : Icons.check_box_outline_blank,
            size: 20,
            color: _pendingMultiple.contains(v.id)
                ? theme.colorScheme.primary
                : context.tt.outline,
          ),
          SizedBox(width: context.tt.rowGap),
          Expanded(child: _buildVariantLabel(context, theme, v)),
        ],
      ),
    ),
  );

  int? _originalRating(RoomPollVariant variant) =>
      _revoting ? variant.myScore : null;

  void _editRating(RoomPollVariant variant, int? score) {
    setState(() {
      if (score == _originalRating(variant)) {
        _pendingRange.remove(variant.id);
      } else {
        _pendingRange[variant.id] = score;
      }
    });
  }

  void _submitRatings() {
    final changes = _pendingRange.entries.toList();
    setState(() {
      _pendingRange.clear();
      _revoting = false;
    });
    for (final change in changes) {
      widget.onVote?.call([change.key], score: change.value ?? 0);
    }
  }

  Widget _buildRangeUnvoted(
    BuildContext context,
    ThemeData theme,
    RoomPollVariant v,
  ) {
    final score = _pendingRange.containsKey(v.id)
        ? _pendingRange[v.id]
        : _originalRating(v);
    final l10n = L10n.of(context)!;
    final captionStyle = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildVariantLabel(context, theme, v),
        RoomPollRatingBar.editable(
          key: ValueKey('poll-rating-bar-${v.id}'),
          variant: v.description,
          selected: score,
          onChanged: (value) => _editRating(v, value),
        ),
        Row(
          children: [
            Expanded(
              child: Text(l10n.beaconRoomPollAgainst, style: captionStyle),
            ),
            Expanded(
              child: Text(
                l10n.beaconRoomPollStronglyFor,
                style: captionStyle,
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSubmitButton(L10n l10n, PollType pollType) {
    final onPressed = switch (pollType) {
      PollType.multiple when _pendingMultiple.isNotEmpty => () => _submitVote(
        _pendingMultiple.toList(),
      ),
      PollType.range when _pendingRange.isNotEmpty => _submitRatings,
      _ => null,
    };
    final button = FilledButton(
      onPressed: onPressed,
      child: Text(
        pollType == PollType.range
            ? l10n.beaconRoomPollSubmitRatings
            : l10n.beaconRoomPollSubmit,
      ),
    );
    if (onPressed != null) return button;
    // The disabled button still owns its hit target, not the message bubble.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: () {},
      child: button,
    );
  }

  /// Primary result label for a variant: average score for range polls,
  /// percentage of votes otherwise.
  String _primaryResultLabel(RoomPollVariant v) {
    final poll = widget.poll;
    if (poll.pollType == PollType.range) {
      return switch (v.avgScore) {
        final average? => average.toStringAsFixed(1),
        null => '—',
      };
    }
    return '${(poll.percentageFor(v.id) * 100).round()}%';
  }

  /// The option text. The poll author also sees its result before voting,
  /// under the text: the end of the row is where the chat's jump button floats.
  Widget _buildVariantLabel(
    BuildContext context,
    ThemeData theme,
    RoomPollVariant v,
  ) {
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(v.description, style: theme.textTheme.bodyMedium),
        if (widget.isAuthor)
          Wrap(
            spacing: context.tt.tightGap,
            children: [
              Text(_primaryResultLabel(v), style: style),
              Text('(${v.votesCount})', style: style),
            ],
          ),
      ],
    );
  }

  Widget _buildVoterAvatarsWrap({
    required BuildContext context,
    required ThemeData theme,
    required List<String> voterIds,
    required Map<String, BeaconParticipant> participantsByUserId,
  }) {
    final cs = theme.colorScheme;
    final shown = voterIds.take(_kMaxShownVoterAvatars).toList();
    final overflow = voterIds.length - shown.length;
    return Wrap(
      spacing: context.tt.tightGap * 2,
      runSpacing: context.tt.tightGap,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final uid in shown)
          Builder(
            builder: (context) {
              final p = participantsByUserId[uid];
              final title = p?.userTitle.trim().isNotEmpty ?? false
                  ? p!.userTitle
                  : uid.substring(0, 6);
              final profile = p == null
                  ? Profile(id: uid, displayName: title)
                  : profileForBeaconParticipant(p);
              return Tooltip(
                message: title,
                child: SelfAwareAvatar.tiny(
                  profile: profile,
                  size: _kVoterAvatarSize,
                ),
              );
            },
          ),
        if (overflow > 0)
          Container(
            width: _kVoterAvatarSize,
            height: _kVoterAvatarSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: cs.surfaceContainerHigh,
              border: Border.all(color: context.tt.outlineVariant),
            ),
            alignment: Alignment.center,
            child: Text(
              '+$overflow',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context)!;
    final cs = theme.colorScheme;
    final poll = widget.poll;
    final voted = _isVoted;
    final showVoters =
        !poll.isAnonymous && (_isReadOnly || poll.hasVoted || widget.isAuthor);

    final participantsByUserId = <String, BeaconParticipant>{
      for (final p in widget.participants) p.userId: p,
    };
    final voterIds = showVoters
        ? poll.variants.expand((v) => v.voterIds ?? <String>[]).toSet().toList()
        : <String>[];
    final voteCount = Text(
      _isReadOnly
          ? l10n.beaconRoomPollClosedVotesCount(poll.totalVotes)
          : l10n.beaconRoomPollVotesCount(poll.totalVotes),
      style: theme.textTheme.bodySmall?.copyWith(
        color: cs.onSurfaceVariant,
      ),
    );

    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: context.tt.cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Poll icon + question
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(
                    right: context.tt.rowGap,
                    top: context.tt.tightGap,
                  ),
                  child: Icon(Icons.poll, size: 18, color: cs.primary),
                ),
                Expanded(
                  child: Text(
                    poll.question,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: context.tt.rowGap),

            // Poll controls stay out of the focus tree so they do not hold
            // primary focus after interaction. A focused Slider FocusNode can
            // leave the composer with a cursor but no soft keyboard on mobile.
            ExcludeFocus(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...poll.variants.map(
                    (v) => Padding(
                      padding: EdgeInsets.only(top: context.tt.iconTextGap),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (voted)
                            _PollResultRow(
                              poll: poll,
                              variant: v,
                              value: _primaryResultLabel(v),
                            )
                          else
                            switch (poll.pollType) {
                              PollType.multiple => _buildMultipleUnvoted(
                                context,
                                theme,
                                v,
                              ),
                              PollType.range => _buildRangeUnvoted(
                                context,
                                theme,
                                v,
                              ),
                              _ => _buildSingleUnvoted(context, theme, v),
                            },
                          if (showVoters)
                            if (v.voterIds case final voterIds?
                                when voterIds.isNotEmpty)
                              Padding(
                                padding: EdgeInsets.only(
                                  top: context.tt.tightGap * 2,
                                  left: context.tt.tightGap * 2,
                                  right: context.tt.tightGap * 2,
                                ),
                                child: _buildVoterAvatarsWrap(
                                  context: context,
                                  theme: theme,
                                  voterIds: voterIds,
                                  participantsByUserId: participantsByUserId,
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                  if (!voted && poll.pollType != PollType.single) ...[
                    SizedBox(height: context.tt.rowGap),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: _buildSubmitButton(l10n, poll.pollType),
                    ),
                  ],
                ],
              ),
            ),

            SizedBox(height: context.tt.rowGap),
            Wrap(
              spacing: context.tt.rowGap,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (voterIds.isEmpty)
                  voteCount
                else
                  TextButton(
                    style: TextButton.styleFrom(
                      alignment: AlignmentDirectional.centerStart,
                      minimumSize: const Size(
                        kMinInteractiveDimension,
                        kMinInteractiveDimension,
                      ),
                    ),
                    onPressed: () => showTenturaAdaptiveSheet<void>(
                      context: context,
                      builder: (sheetContext) => SafeArea(
                        child: TenturaSheetBody(
                          padding: EdgeInsets.zero,
                          header: TenturaSheetHeader(
                            title: l10n.beaconRoomPollVotesCount(
                              poll.totalVotes,
                            ),
                            subtitle: poll.question,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final id in voterIds)
                                ListTile(
                                  title: Text(
                                    participantsByUserId[id]?.displayLabel(
                                          l10n.unknownPerson,
                                        ) ??
                                        l10n.unknownPerson,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    child: voteCount,
                  ),
                if (!_isReadOnly && voted && poll.allowRevote)
                  ExcludeFocus(
                    child: TextButton(
                      onPressed: () => setState(() {
                        _revoting = true;
                        _pendingMultiple = poll.myVariantIds.toSet();
                        _pendingRange.clear();
                      }),
                      child: Text(l10n.beaconRoomPollChangeAnswer),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One option of a poll's results, the same for every poll type: the value in a
/// fixed column with the vote count under it, then the option text above the bar.
/// No number stands at the end of the row: the chat's jump button floats there.
class _PollResultRow extends StatelessWidget {
  const _PollResultRow({
    required this.poll,
    required this.variant,
    required this.value,
  });

  /// Holds «100%» on one line; grows with the text scale.
  static const _kValueColumnWidth = 44.0;
  static const _kCheckSize = 16.0;

  final RoomPollData poll;
  final RoomPollVariant variant;

  /// Percentage of votes, or the average score of a range poll.
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final isMine = poll.isMyVote(variant.id);
    final isRange = poll.pollType == PollType.range;
    final ownScore = variant.myScore;
    final padding = tt.tightGap * 2;

    return Semantics(
      container: true,
      excludeSemantics: true,
      selected: isMine ? true : null,
      label: [
        l10n.beaconRoomPollOptionSemantic(
          variant.description,
          l10n.beaconRoomPollVotesCount(variant.votesCount),
        ),
        if (isRange) l10n.beaconRoomPollRatingAverage(value) else value,
        if (isRange && ownScore != null) l10n.beaconRoomPollOwnRating(ownScore),
      ].join(', '),
      child: Container(
        // Always a decoration: adding or removing one would rebuild the bar.
        decoration: BoxDecoration(
          color: isMine ? cs.primaryContainer.withValues(alpha: 0.4) : null,
          borderRadius: BorderRadius.circular(TenturaRadii.inset),
        ),
        padding: EdgeInsets.all(padding),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(_kValueColumnWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    value,
                    maxLines: 1,
                    softWrap: false,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: isMine ? cs.primary : cs.onSurface,
                    ),
                  ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (isMine)
                        Icon(
                          Icons.check,
                          size: _kCheckSize,
                          color: cs.primary,
                        ),
                      Text(
                        '(${variant.votesCount})',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            SizedBox(width: tt.rowGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    variant.description,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: isMine ? FontWeight.w700 : FontWeight.normal,
                    ),
                  ),
                  SizedBox(height: padding),
                  RoomPollRatingBar.result(
                    key: ValueKey('poll-rating-bar-${variant.id}'),
                    fraction: isRange
                        ? (variant.avgScore ?? 0) / pollRatingMax
                        : poll.percentageFor(variant.id),
                    isOwn: isMine,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
