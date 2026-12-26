import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_owner_summary.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_summary.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_coordination_phase.dart';
import 'package:tentura/domain/entity/beacon_identity.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/presenter/beacon_phase_presenter.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';
import 'package:tentura/ui/widget/beacon_image.dart';
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';

/// Typed list-card preview — not an action-capable [Beacon].
class BeaconRequestPreviewData {
  const BeaconRequestPreviewData({
    required this.beaconId,
    required this.title,
    required this.status,
    required this.phaseStatus,
    required this.coverSource,
    required this.needs,
    this.author,
    this.admittedHelpers = const [],
    this.admittedHelperCount = 0,
    this.description,
    this.coverImageId,
    this.coverThumbImageId,
    this.primaryNeedSlug,
  });

  final String beaconId;
  final String title;
  final Profile? author;
  final List<Profile> admittedHelpers;
  final int admittedHelperCount;
  final BeaconStatus status;
  final BeaconPhaseStatusPresentation phaseStatus;
  final String? description;
  final BeaconCoverSource coverSource;
  final String? coverImageId;
  final String? coverThumbImageId;
  final String? primaryNeedSlug;
  final Set<String> needs;

  factory BeaconRequestPreviewData.fromHierarchySummary(
    L10n l10n,
    BeaconHierarchySummary summary, {
    required DateTime now,
  }) {
    final owner = summary.owner;
    return BeaconRequestPreviewData(
      beaconId: summary.beaconId,
      title: summary.title?.trim().isNotEmpty == true
          ? summary.title!.trim()
          : l10n.beaconUntitled,
      author: owner == null
          ? null
          : Profile(
              id: owner.id,
              displayName: owner.displayName,
              image: _avatarImage(owner),
            ),
      admittedHelpers: [
        for (final h in summary.admittedHelperPreviews)
          Profile(
            id: h.id,
            displayName: h.displayName,
            image: _avatarImage(h),
          ),
      ],
      admittedHelperCount: summary.admittedHelperCount,
      status: summary.status,
      phaseStatus: phaseStatusForHierarchyStatus(
        l10n,
        summary.status,
        statusChangedAt: summary.statusChangedAt,
        now: now,
      ),
      description: summary.description?.trim().isNotEmpty == true
          ? summary.description!.trim()
          : null,
      coverSource: summary.coverSource,
      coverImageId: summary.coverImageId,
      coverThumbImageId: summary.coverThumbImageId,
      primaryNeedSlug: summary.primaryNeedSlug,
      needs: summary.needs,
    );
  }

  factory BeaconRequestPreviewData.fromBeacon(
    L10n l10n,
    Beacon beacon, {
    required DateTime now,
    BeaconPhaseStatusPresentation? phaseStatus,
  }) {
    return BeaconRequestPreviewData(
      beaconId: beacon.id,
      title: beacon.title.trim().isNotEmpty
          ? beacon.title.trim()
          : l10n.beaconUntitled,
      author: beacon.author.id.isEmpty ? null : beacon.author,
      admittedHelpers: beacon.admittedHelperUsers,
      admittedHelperCount: beacon.admittedHelperCount,
      status: beacon.status,
      phaseStatus:
          phaseStatus ??
          phaseStatusForHierarchyStatus(
            l10n,
            beacon.status,
            statusChangedAt: beacon.statusChangedAt,
            now: now,
          ),
      description: beacon.description.trim().isNotEmpty
          ? beacon.description.trim()
          : null,
      coverSource: beacon.coverSource,
      coverImageId: beacon.coverImageId,
      coverThumbImageId: beacon.coverThumb?.id,
      primaryNeedSlug: beacon.primaryNeedSlug,
      needs: beacon.needs,
    );
  }

  static ImageEntity? _avatarImage(BeaconHierarchyOwnerSummary owner) {
    final id = owner.avatarImageId;
    if (id == null || id.isEmpty) return null;
    return ImageEntity(id: id, authorId: owner.id);
  }
}

BeaconCoordinationPhase phaseForHierarchyStatus(BeaconStatus status) =>
    switch (status) {
      BeaconStatus.draft => BeaconCoordinationPhase.draft,
      BeaconStatus.reviewOpen => BeaconCoordinationPhase.wrappingUp,
      BeaconStatus.closed => BeaconCoordinationPhase.closed,
      BeaconStatus.cancelled => BeaconCoordinationPhase.cancelled,
      BeaconStatus.deleted => BeaconCoordinationPhase.closed,
      _ => BeaconCoordinationPhase.openFloor,
    };

BeaconPhaseStatusPresentation phaseStatusForHierarchyStatus(
  L10n l10n,
  BeaconStatus status, {
  required DateTime now,
  DateTime? statusChangedAt,
}) {
  final terminal = status.isTerminal;
  return formatBeaconPhaseStatus(
    l10n,
    BeaconCoordinationPhaseResult(
      phase: phaseForHierarchyStatus(status),
      suggestedAction: BeaconPhasePrimaryAction.none,
      rowHarmony: BeaconPhaseRowHarmony.empty,
      lifecycleEndedAt: terminal ? statusChangedAt : null,
      slot2Kind: terminal && statusChangedAt != null
          ? BeaconPhaseSlot2Kind.lifecycleEndedAt
          : BeaconPhaseSlot2Kind.none,
    ),
    now: now,
  );
}

BeaconIdentity resolveRequestPreviewIdentity(
  BeaconRequestPreviewData data, {
  required bool allowPhoto,
}) {
  if (allowPhoto && data.coverSource == BeaconCoverSource.photo) {
    final thumbId = data.coverThumbImageId;
    if (thumbId != null && thumbId.isNotEmpty) {
      return BeaconIdentityPhoto(
        ImageEntity(
          id: thumbId,
          authorId: data.author?.id ?? '',
        ),
      );
    }
    final coverId = data.coverImageId;
    if (coverId != null && coverId.isNotEmpty) {
      return BeaconIdentityPhoto(
        ImageEntity(
          id: coverId,
          authorId: data.author?.id ?? '',
        ),
      );
    }
  }
  final slug = data.primaryNeedSlug;
  if (slug != null && data.needs.contains(slug)) {
    final tag = CapabilityTag.fromSlug(slug);
    if (tag != null) return BeaconIdentitySymbol(tag);
  }
  return const BeaconIdentityNeutral();
}

/// Where a Requests-list card's title text starts, measured from the card's
/// content edge: one compact media slot and the avatar–text gap
/// ([BeaconRequestPreviewIdentity] with [BeaconRequestPreviewIdentity.statusAsEyebrow]
/// and no [BeaconRequestPreviewIdentity.identitySize]). Content that belongs
/// to the title, like a card's single footer action, starts here too.
double beaconRequestPreviewTextStart(TenturaTokens tt) =>
    tt.compactMediaSlotSize + tt.avatarTextGap;

/// Shared request-list identity: tile, title, status, named people, face pile.
///
/// Desk wrappers supply [trailing] (overflow menu). Child cards pass
/// [showDescription] and omit trailing.
class BeaconRequestPreviewIdentity extends StatelessWidget {
  const BeaconRequestPreviewIdentity({
    required this.data,
    required this.currentUserId,
    this.trailing,
    this.titleFooter,
    this.titleMaxLines = 2,
    this.showDescription = false,
    this.showPeople = true,
    this.showAuthorName = true,
    this.identitySize,
    this.eyebrow,
    this.statusAsEyebrow = false,
    this.statusSemanticsIdentifier,
    this.counter,
    this.titleContext,
    super.key,
  });

  final BeaconRequestPreviewData data;
  final String currentUserId;
  final Widget? trailing;
  final Widget? titleFooter;
  final int titleMaxLines;
  final bool showDescription;
  final bool showPeople;

  /// Omit the separate name when supporting copy already names the author.
  final bool showAuthorName;
  final double? identitySize;
  final String? eyebrow;
  final bool statusAsEyebrow;
  final String? statusSemanticsIdentifier;

  /// Unread marks at the top end, before [trailing], on the eyebrow line.
  final Widget? counter;

  /// One line right under the title (e.g. «Пока нет предложений»), beside
  /// the menu like the title itself.
  final Widget? titleContext;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final author = data.author;
    final helpers = data.admittedHelpers;
    // The face pile already shows who is involved, author starred. The name is
    // spelled out only when it is someone else's Request — «От <you>» says
    // nothing.
    final authorName =
        !showAuthorName || author == null || author.id == currentUserId
        ? ''
        : author.displayName.trim();

    final label = eyebrow?.trim();
    final hasExplicitEyebrow = label != null && label.isNotEmpty;
    final redesigned = statusAsEyebrow || hasExplicitEyebrow;
    final titleStyle = redesigned
        ? TenturaText.cardTitle(scheme.onSurface)
        : theme.textTheme.titleSmall!.copyWith(color: scheme.onSurface);

    final statusLine = data.phaseStatus.statusLine.trim();
    Widget? statusText;
    if (statusLine.isNotEmpty) {
      statusText = statusAsEyebrow
          ? Text(
              statusLine,
              style: TenturaText.eyebrow(scheme.onSurfaceVariant),
            )
          : TenturaStatusLine(
              slot1: data.phaseStatus.slot1,
              slot2: data.phaseStatus.slot2,
              slot1Tone: data.phaseStatus.slot1Tone,
              slot2Tone: data.phaseStatus.slot2Tone,
              overflow: TextOverflow.visible,
            );
      final id = statusSemanticsIdentifier;
      if (id != null) {
        statusText = Semantics(identifier: id, child: statusText);
      }
    }

    final menuReserve = trailing == null
        ? 0.0
        : kBeaconCardMenuSlotWidth + tt.tightGap;
    Widget reserveMenuWidth(Widget child) => menuReserve <= 0
        ? child
        : Padding(
            padding: EdgeInsetsDirectional.only(end: menuReserve),
            child: child,
          );

    final headColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasExplicitEyebrow)
          reserveMenuWidth(
            Text(
              label.toUpperCase(),
              style: TenturaText.eyebrow(scheme.onSurfaceVariant),
            ),
          )
        else if (statusAsEyebrow &&
            (statusText != null || counter != null)) ...[
          reserveMenuWidth(
            Row(
              children: [
                Expanded(child: statusText ?? const SizedBox.shrink()),
                if (counter case final counter?) ...[
                  SizedBox(width: tt.iconTextGap),
                  counter,
                ],
              ],
            ),
          ),
          const SizedBox(height: TenturaSpacing.cardStatusToTitle),
        ],
        // Under an eyebrow line only the title's first line is level with the
        // menu glyph; without one the first two are.
        if (menuReserve > 0 && redesigned)
          _TitleBesideMenu(
            data.title.isEmpty ? '—' : data.title,
            style: titleStyle,
            maxLines: titleMaxLines,
            menuReserve: menuReserve,
          )
        else
          reserveMenuWidth(
            Text(
              data.title.isEmpty ? '—' : data.title,
              style: titleStyle,
              maxLines: titleMaxLines,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (!statusAsEyebrow && statusText != null)
          reserveMenuWidth(statusText),
        if (titleContext case final context?) ...[
          const SizedBox(height: TenturaSpacing.cardTitleToContext),
          reserveMenuWidth(context),
        ],
      ],
    );
    // The menu lies on top at 48×48; the head is at least as tall, so the
    // whole target stays inside the Stack and can be hit.
    final titleColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: trailing == null ? 0 : kBeaconCardMenuSlotHeight,
              ),
              child: headColumn,
            ),
            if (trailing != null)
              PositionedDirectional(
                top: 0,
                end: 0,
                child: SizedBox(
                  width: kBeaconCardMenuSlotWidth,
                  height: kBeaconCardMenuSlotHeight,
                  child: trailing,
                ),
              ),
          ],
        ),
        ?titleFooter,
      ],
    );

    final finished = redesigned && data.status.isFinished;
    final identity = finished
        ? const BeaconIdentityNeutral()
        : resolveRequestPreviewIdentity(data, allowPhoto: true);
    // Requests: one compact slot for every identity, so the text of photo,
    // category and fallback cards starts at the same x.
    final leadingSize =
        identitySize ??
        (redesigned ? tt.compactMediaSlotSize : kBeaconCardHeaderIconSize);
    final tileSize = redesigned && identity is! BeaconIdentityPhoto
        ? tt.categoryTileSize
        : leadingSize;
    final hasFacePile =
        BeaconInvolvedPeopleFacePile.hasVisibleProfiles(
          author: author,
          involvedProfiles: helpers,
        ) &&
        (!redesigned ||
            (author != null && author.id != currentUserId) ||
            helpers.any((helper) => helper.id != currentUserId));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox.square(
              dimension: leadingSize,
              child: Center(
                child: _PreviewIdentityTile(
                  data: data,
                  identity: identity,
                  size: tileSize,
                  redesigned: redesigned,
                  finished: finished,
                ),
              ),
            ),
            SizedBox(width: tt.avatarTextGap),
            Expanded(child: titleColumn),
          ],
        ),
        if (showPeople && (authorName.isNotEmpty || hasFacePile)) ...[
          SizedBox(height: tt.tightGap),
          Padding(
            // Under the title column, not under the tile: the people line
            // belongs to the text it describes.
            padding: EdgeInsetsDirectional.only(
              start: leadingSize + tt.avatarTextGap,
            ),
            child: Row(
              children: [
                if (authorName.isNotEmpty)
                  Flexible(
                    child: Text(
                      l10n.requestCardAuthorLine(authorName),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (authorName.isNotEmpty && hasFacePile)
                  SizedBox(width: tt.iconTextGap),
                if (hasFacePile)
                  BeaconInvolvedPeopleFacePile(
                    author: author,
                    involvedProfiles: helpers,
                    helperCount: data.admittedHelperCount,
                    currentUserId: currentUserId,
                  ),
              ],
            ),
          ),
        ],
        if (showDescription && data.description != null) ...[
          SizedBox(height: tt.rowGap),
          Text(
            data.description!,
            style: TenturaText.bodySmall(scheme.onSurfaceVariant),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }
}

/// A title whose first line ends before the overflow menu while the next ones
/// use the full width below it.
///
/// It stays one [Text] with the title as its plain text: the space at the end
/// of the first line is widened by [menuReserve], so the next word wraps as
/// if the line were that much shorter. No design-system text does this;
/// a plain [Text] can only be narrowed as a whole.
class _TitleBesideMenu extends StatelessWidget {
  const _TitleBesideMenu(
    this.title, {
    required this.style,
    required this.maxLines,
    required this.menuReserve,
  });

  final String title;
  final TextStyle style;
  final int maxLines;
  final double menuReserve;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final painter = TextPainter(
        text: TextSpan(
          text: title,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
      )..layout(maxWidth: math.max(0, constraints.maxWidth - menuReserve));
      final firstLineEnd = painter
          .getLineBoundary(const TextPosition(offset: 0))
          .end;
      painter.dispose();

      final firstLine = title.substring(0, firstLineEnd).characters;
      if (firstLineEnd >= title.length || firstLine.isEmpty) {
        return Text(
          title,
          style: style,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
        );
      }
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(text: firstLine.skipLast(1).string),
            TextSpan(
              text: firstLine.last,
              style: style.copyWith(letterSpacing: menuReserve),
            ),
            TextSpan(text: title.substring(firstLineEnd)),
          ],
        ),
        style: style,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
    },
  );
}

class _PreviewIdentityTile extends StatelessWidget {
  const _PreviewIdentityTile({
    required this.data,
    required this.identity,
    required this.size,
    required this.redesigned,
    required this.finished,
  });

  final BeaconRequestPreviewData data;
  final BeaconIdentity identity;
  final double size;
  final bool redesigned;
  final bool finished;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    // #416: the title is printed right beside the tile; naming the tile
    // after it too made a screen reader say the title twice.
    final label = switch (identity) {
      BeaconIdentitySymbol(:final tag) when l10n != null => tag.labelOf(l10n),
      _ => null,
    };
    return TenturaIdentityTileFrame(
      size: size,
      semanticsLabel: label,
      showFrame:
          identity is! BeaconIdentitySymbol &&
          !(redesigned && identity is BeaconIdentityPhoto),
      child: _content(context, identity),
    );
  }

  Widget _content(BuildContext context, BeaconIdentity identity) =>
      switch (identity) {
        BeaconIdentityPhoto(:final image) => _photo(context, image),
        BeaconIdentitySymbol(:final tag) => TenturaCapabilityGlyph.category(
          tag: tag,
          size: size,
          finished: data.status.isFinished,
        ),
        BeaconIdentityNeutral() => BeaconIdentityNeutralGlyph(
          size: size,
          finished: finished,
        ),
      };

  Widget _photo(BuildContext context, ImageEntity image) {
    final cacheExtent = (size * MediaQuery.devicePixelRatioOf(context)).round();
    final ownerId = image.authorId.isNotEmpty
        ? image.authorId
        : (data.author?.id ?? '');
    final url = serverImageUrl(authorId: ownerId, imageId: image.id);
    if (redesigned) {
      return TenturaPhoto.network(
        url: url,
        cacheExtent: cacheExtent,
        radius: TenturaRadii.thumbnail,
        frameBuilder: beaconImageFadeInOverPlaceholder,
        errorBuilder: (_, _, _) => _photoErrorFallback(context, image),
      );
    }
    return Image(
      image: ResizeImage.resizeIfNeeded(
        cacheExtent,
        cacheExtent,
        serverImageProvider(url),
      ),
      fit: BoxFit.cover,
      width: size,
      height: size,
      // #816: a token-coloured tile until the photo decodes.
      frameBuilder: beaconImageFadeInOverPlaceholder,
      errorBuilder: (_, _, _) => _photoErrorFallback(context, image),
    );
  }

  Widget _photoErrorFallback(BuildContext context, ImageEntity failed) {
    final thumbId = data.coverThumbImageId;
    final coverId = data.coverImageId;
    if (thumbId != null &&
        failed.id == thumbId &&
        coverId != null &&
        coverId != thumbId) {
      return _photo(
        context,
        ImageEntity(id: coverId, authorId: data.author?.id ?? ''),
      );
    }
    return _content(
      context,
      resolveRequestPreviewIdentity(data, allowPhoto: false),
    );
  }
}
