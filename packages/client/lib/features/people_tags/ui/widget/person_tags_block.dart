import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/undo_snack_bar.dart';
import 'package:tentura_root/domain/entity/person_auto_tag_kind.dart';

import 'add_to_tag_sheet.dart';
import 'person_auto_tag_name.dart';
import 'person_own_tag_chip.dart';
import 'people_tag_profiles.dart';

/// The viewer's private tags on one person: own tags with ×, the automatic
/// ones without, and an action to edit the person's tag membership.
class PersonTagsBlock extends StatefulWidget {
  const PersonTagsBlock({
    required this.personId,
    this.trust,
    this.showHeading = true,
    this.showAutomatic = true,
    this.compact = true,
    super.key,
  }) : onChanged = null;

  const PersonTagsBlock.forPlaceholder({
    required this.personId,
    required Future<void> Function() this.onChanged,
    super.key,
  }) : trust = null,
       showHeading = false,
       showAutomatic = false,
       compact = false;

  final String personId;

  /// Live explicit trust from the selected profile, including pending writes.
  /// Other automatic tags still come from the person's server snapshot.
  final PersonTrustFacts? trust;

  /// When embedded in the profile tags section, the outer title covers this block.
  final bool showHeading;

  final bool showAutomatic;
  final bool compact;
  final Future<void> Function()? onChanged;

  @override
  State<PersonTagsBlock> createState() => _PersonTagsBlockState();
}

class _PersonTagsBlockState extends State<PersonTagsBlock> {
  final _peopleTags = GetIt.I<PeopleTagsCase>();
  final _profiles = PeopleTagProfiles();
  PersonAutoFacts? _auto;

  @override
  void initState() {
    super.initState();
    unawaited(_peopleTags.ensureLoaded().catchError((Object _) {}));
    _updateAutoFacts();
  }

  @override
  void didUpdateWidget(PersonTagsBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateAutoFacts();
  }

  void _updateAutoFacts() {
    if (!widget.showAutomatic) {
      _auto = null;
      return;
    }
    (_auto ??= PersonAutoFacts(
      widget.personId,
      widget.trust,
      preferLiveTrust: true,
    )).update(widget.personId, widget.trust);
  }

  Future<void> _remove(PersonTag tag) async {
    final l10n = L10n.of(context)!;
    final target = widget;
    final inviterId = _peopleTags.inheritedFrom(tag.id, target.personId);
    try {
      await _peopleTags.removeFromTag(
        personId: target.personId,
        tagId: tag.id,
      );
      await target.onChanged?.call();
      if (!mounted) return;
      showUndoSnackBar(
        context,
        text: l10n.peopleTagsRemovedFromPersonOnPeer(tag.name),
        onUndo: () => unawaited(
          _undoRemove(tag: tag, inviterId: inviterId, target: target),
        ),
      );
    } catch (e, s) {
      if (mounted) {
        showSnackBar(
          context,
          isError: true,
          text: e.toString(),
          error: e,
          stackTrace: s,
        );
      }
    }
  }

  Future<void> _undoRemove({
    required PersonTag tag,
    required String? inviterId,
    required PersonTagsBlock target,
  }) async {
    try {
      await _peopleTags.addToTag(
        personId: target.personId,
        tagId: tag.id,
      );
      if (inviterId != null) {
        _peopleTags.restoreInheritedMarker(
          tagId: tag.id,
          personId: target.personId,
          inviterId: inviterId,
        );
      }
      await target.onChanged?.call();
    } catch (e, s) {
      if (mounted) {
        showSnackBar(
          context,
          isError: true,
          text: e.toString(),
          error: e,
          stackTrace: s,
        );
      }
    }
  }

  Future<void> _keep(String tagId) async {
    try {
      await _peopleTags.keepInherited(
        personId: widget.personId,
        tagId: tagId,
      );
    } catch (e, s) {
      if (mounted) {
        showSnackBar(
          context,
          isError: true,
          text: e.toString(),
          error: e,
          stackTrace: s,
        );
      }
    }
  }

  Future<void> _ensureInviterProfiles(Set<String> inviterIds) async {
    if (inviterIds.isEmpty) return;
    final arrived = await _profiles.ensure(inviterIds);
    if (arrived && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final textTheme = Theme.of(context).textTheme;
    final tt = context.tt;
    final spacing = tt.iconTextGap * 2;
    final runSpacing = tt.tightGap * 2;
    final maxChipWidth =
        MediaQuery.sizeOf(context).width - tt.screenHPadding * 2;
    void addTag() => unawaited(
      showAddToTagSheet(
        context,
        personId: widget.personId,
        onChanged: widget.onChanged,
      ),
    );
    return StreamBuilder<void>(
      stream: _peopleTags.changes,
      builder: (context, _) {
        final own = _peopleTags.tagsOfPerson(widget.personId);
        final inviterIds = {
          for (final tag in _peopleTags.tags)
            if (own.contains(tag.id) &&
                _peopleTags.isInheritedMember(tag.id, widget.personId))
              _peopleTags.inheritedFrom(tag.id, widget.personId),
        }.whereType<String>().toSet();
        unawaited(_ensureInviterProfiles(inviterIds));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.showHeading) ...[
              Text(l10n.peopleTagsYourTags, style: textTheme.labelLarge),
              SizedBox(height: runSpacing),
            ],
            Wrap(
              spacing: spacing,
              runSpacing: runSpacing,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final tag in _peopleTags.tags)
                  if (own.contains(tag.id))
                    PersonOwnTagChip(
                      tag: tag,
                      personId: widget.personId,
                      profiles: _profiles,
                      maxWidth: maxChipWidth,
                      compact: widget.compact,
                      onKeep: () => unawaited(_keep(tag.id)),
                      onRemove: () => unawaited(_remove(tag)),
                    ),
                if (widget.compact)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size(0, tt.tagHeight),
                      padding: EdgeInsets.symmetric(horizontal: tt.iconTextGap),
                      side: BorderSide(color: tt.addTagOutline),
                      textStyle: TenturaText.labelMedium(tt.text),
                    ),
                    onPressed: addTag,
                    child: Text(l10n.profilePrivateTagsAdd),
                  )
                else
                  TextButton(
                    onPressed: addTag,
                    child: Text(l10n.constellationTagRowAdd),
                  ),
              ],
            ),
            if (_auto case final auto?)
              PersonAutoTagsRow.forFacts(auto, connectionDetails: false),
          ],
        );
      },
    );
  }
}

typedef PersonTrustFacts = ({bool viewerTrusts, bool trustsViewer});

/// The current snapshot read for one person, shared by both tag placements.
/// The graph already has live trust; the profile starts from the wire facts
/// and only overrides that snapshot when its relationship changes on screen.
final class PersonAutoFacts {
  PersonAutoFacts(
    String personId,
    PersonTrustFacts? trust, {
    bool preferLiveTrust = false,
  }) : _personId = personId,
       _trust = trust,
       _preferLiveTrust = preferLiveTrust,
       _initiallyPreferLiveTrust = preferLiveTrust,
       _snapshot = _load(personId);

  String _personId;
  PersonTrustFacts? _trust;
  bool _preferLiveTrust;
  final bool _initiallyPreferLiveTrust;
  Future<List<PersonAutoTagOf>> _snapshot;

  static Future<List<PersonAutoTagOf>> _load(String personId) =>
      GetIt.I<PeopleTagsCase>().autoTagsOf(personId);

  void update(String personId, PersonTrustFacts? trust) {
    if (personId != _personId) {
      _personId = personId;
      _preferLiveTrust = _initiallyPreferLiveTrust;
      _snapshot = _load(personId);
    } else if (trust != _trust) {
      _preferLiveTrust = true;
    }
    _trust = trust;
  }

  /// One chip per automatic tag kind: the source may emit a row per shared
  /// Request or event, the first row of a kind wins.
  static List<PersonAutoTagOf> _onePerKind(List<PersonAutoTagOf> tags) {
    final seen = <int>{};
    return [
      for (final tag in tags)
        if (seen.add(tag.kind)) tag,
    ];
  }

  List<PersonAutoTagOf> _project(List<PersonAutoTagOf> tags) {
    // The profile starts with the facts from the server. Once trust changes
    // on screen, prefer that live relationship to the original snapshot.
    final trust = _preferLiveTrust ? _trust : null;
    if (trust == null) return _onePerKind(tags);
    const trustKinds = {
      PersonAutoTagKind.mutualContact,
      PersonAutoTagKind.iTrust,
      PersonAutoTagKind.trustsMe,
    };
    return _onePerKind([
      for (final kind in [
        if (trust.viewerTrusts && trust.trustsViewer)
          PersonAutoTagKind.mutualContact,
        if (trust.viewerTrusts) PersonAutoTagKind.iTrust,
        if (trust.trustsViewer) PersonAutoTagKind.trustsMe,
      ])
        PersonAutoTagOf(kind: kind.smallintValue, n: 1, direction: 0),
      for (final tag in tags)
        if (!trustKinds.any((kind) => kind.smallintValue == tag.kind)) tag,
    ]);
  }
}

/// Extracted from [PersonTagsBlock]; [AutoTagChip] supplies the chip visuals,
/// while this section adds the localized heading and wraps the loaded facts.
class PersonAutoTagsRow extends StatelessWidget {
  const PersonAutoTagsRow._({
    required this.facts,
    required this.connectionDetails,
  });

  final List<PersonAutoTagOf> facts;
  final bool connectionDetails;

  static Widget forFacts(
    PersonAutoFacts facts, {
    bool connectionDetails = true,
  }) => FutureBuilder<List<PersonAutoTagOf>>(
    key: ValueKey(facts._snapshot),
    future: facts._snapshot,
    builder: (context, snapshot) {
      final tags = snapshot.data;
      if (connectionDetails && tags == null) return const SizedBox.shrink();
      final auto = facts._project(tags ?? const []);
      return auto.isEmpty
          ? const SizedBox.shrink()
          : PersonAutoTagsRow._(
              facts: auto,
              connectionDetails: connectionDetails,
            );
    },
  );

  static String _autoName(L10n l10n, PersonAutoTagOf tag) {
    final name = personAutoTagName(l10n, tag.kind);
    return tag.n > 1 ? '$name · ${tag.n}' : name;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final runSpacing = tt.tightGap * 2;
    return Padding(
      padding: EdgeInsets.only(top: tt.rowGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (connectionDetails) ...[
            const TenturaHairlineDivider(),
            SizedBox(height: tt.rowGap),
          ],
          Text(
            connectionDetails
                ? l10n.profileConnectionDetails
                : l10n.peopleTagsAutomatic,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          SizedBox(height: runSpacing),
          Wrap(
            spacing: tt.iconTextGap * 2,
            runSpacing: runSpacing,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final tag in facts)
                if (connectionDetails)
                  AutoTagChip.connection(name: _autoName(l10n, tag))
                else
                  AutoTagChip(name: _autoName(l10n, tag)),
            ],
          ),
        ],
      ),
    );
  }
}
