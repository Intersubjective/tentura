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
          Expanded(
            child: Text(v.description, style: theme.textTheme.bodyMedium),
          ),
          if (widget.isAuthor) ..._buildResultLabels(context, theme, v),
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
          Expanded(
            child: Text(v.description, style: theme.textTheme.bodyMedium),
          ),
          if (widget.isAuthor) ..._buildResultLabels(context, theme, v),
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
        Row(
          children: [
            Expanded(
              child: Text(v.description, style: theme.textTheme.bodyMedium),
            ),
            if (widget.isAuthor)
              Flexible(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: context.tt.tightGap * 2,
                  children: _buildResultLabels(
                    context,
                    theme,
                    v,
                    inline: false,
                  ),
                ),
              ),
            SizedBox(width: context.tt.iconTextGap),
            Text(
              score?.toString() ?? '—',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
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

  /// Primary result label for a variant: average score for range polls,
  /// percentage of votes otherwise.
  String _primaryResultLabel(RoomPollVariant v) {
    final poll = widget.poll;
    if (poll.pollType == PollType.range) {
      return switch (v.avgScore) {
        final average? => '${average.toStringAsFixed(1)}/$pollRatingMax',
        null => '—',
      };
    }
    return '${(poll.percentageFor(v.id) * 100).round()}%';
  }

  /// Trailing result labels (primary label + vote count) shown to the poll
  /// author next to the vote controls before they have voted.
  List<Widget> _buildResultLabels(
    BuildContext context,
    ThemeData theme,
    RoomPollVariant v, {
    bool inline = true,
  }) {
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return [
      Text(_primaryResultLabel(v), style: style),
      if (inline) SizedBox(width: context.tt.tightGap * 2),
      Text('(${v.votesCount})', style: style),
    ];
  }

  Widget _buildVotedRow(
    BuildContext context,
    ThemeData theme,
    RoomPollVariant v,
  ) {
    final cs = theme.colorScheme;
    final isMine = widget.poll.isMyVote(v.id);
    final poll = widget.poll;

    final isRange = poll.pollType == PollType.range;
    final primaryLabel = _primaryResultLabel(v);
    final l10n = L10n.of(context)!;
    final optionLabel = l10n.beaconRoomPollOptionSemantic(
      v.description,
      l10n.beaconRoomPollVotesCount(v.votesCount),
    );
    final label = Text(
      primaryLabel,
      style: theme.textTheme.bodySmall?.copyWith(
        color: isMine ? cs.primary : cs.onSurfaceVariant,
        fontWeight: isMine ? FontWeight.w600 : FontWeight.normal,
      ),
    );
    final count = Text(
      '(${v.votesCount})',
      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
    );

    final row = Container(
      decoration: isMine
          ? BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(context.tt.buttonRadius),
            )
          : null,
      padding: EdgeInsets.symmetric(
        vertical: context.tt.tightGap * 2,
        horizontal: context.tt.tightGap * 2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (_isReadOnly && !isMine)
                Icon(Icons.bar_chart, size: 20, color: cs.onSurfaceVariant)
              else if (poll.pollType == PollType.single)
                Icon(
                  isMine
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 20,
                  color: isMine ? cs.primary : cs.onSurfaceVariant,
                )
              else if (poll.pollType == PollType.multiple)
                Icon(
                  isMine ? Icons.check_box : Icons.check_box_outline_blank,
                  size: 20,
                  color: isMine ? cs.primary : cs.onSurfaceVariant,
                )
              else
                Icon(Icons.bar_chart, size: 20, color: cs.onSurfaceVariant),
              SizedBox(width: context.tt.rowGap),
              Expanded(
                child: Text(
                  v.description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: isMine ? FontWeight.w700 : FontWeight.normal,
                  ),
                ),
              ),
              if (isRange)
                Flexible(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: context.tt.tightGap * 2,
                    children: [label, count],
                  ),
                )
              else ...[
                label,
                SizedBox(width: context.tt.tightGap * 2),
                count,
              ],
            ],
          ),
          SizedBox(height: context.tt.tightGap * 2),
          if (isRange)
            RoomPollRatingBar.result(
              key: ValueKey('poll-rating-bar-${v.id}'),
              variant: v.description,
              average: v.avgScore,
              ownScore: v.myScore,
            )
          else
            ClipRRect(
              borderRadius: BorderRadius.circular(TenturaRadii.accentBar),
              child: LinearProgressIndicator(
                value: poll.percentageFor(v.id),
                minHeight: 4,
                semanticsLabel: optionLabel,
                backgroundColor: cs.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation<Color>(
                  isMine ? cs.primary : cs.secondary,
                ),
              ),
            ),
        ],
      ),
    );
    if (!isRange) return row;
    final own = v.myScore;
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: [
        optionLabel,
        l10n.beaconRoomPollRatingAverage(primaryLabel),
        if (own != null) l10n.beaconRoomPollOwnRating(own),
      ].join(', '),
      child: row,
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
      l10n.beaconRoomPollVotesCount(poll.totalVotes),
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
            if (_isReadOnly) ...[
              SizedBox(height: context.tt.tightGap),
              Text(
                l10n.beaconRoomPollClosedVotesCount(poll.totalVotes),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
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
                            _buildVotedRow(context, theme, v)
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
                    FilledButton(
                      onPressed: switch (poll.pollType) {
                        PollType.multiple when _pendingMultiple.isNotEmpty =>
                          () {
                            _submitVote(_pendingMultiple.toList());
                          },
                        PollType.range when _pendingRange.isNotEmpty =>
                          _submitRatings,
                        _ => null,
                      },
                      child: Text(
                        poll.pollType == PollType.range
                            ? l10n.beaconRoomPollSubmitRatings
                            : l10n.beaconRoomPollSubmit,
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // Keep the voter-list link available after voting closes.
            // Anonymous closed polls carry only the count in the header.
            if (!_isReadOnly || voterIds.isNotEmpty) ...[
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
                        builder: (sheetContext) => ListView(
                          shrinkWrap: true,
                          padding: sheetContext.tt.cardPadding,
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
          ],
        ),
      ),
    );
  }
}
