import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/use_case/people_tags_case.dart';
import 'person_auto_tag_name.dart';

/// One tag a list of people can be narrowed by: the viewer's own or an
/// automatic one.
@immutable
class PeopleTagFilterOption {
  const PeopleTagFilterOption({
    required this.id,
    required this.name,
    required this.count,
    this.glyph,
    this.color,
    this.autoKind,
  });

  static String autoId(int kind) => 'auto-$kind';

  final String id;
  final String name;

  /// Everyone in the tag, whether or not the list shows them.
  final int count;

  /// Own tags only.
  final String? glyph;
  final int? color;

  /// Automatic tags only.
  final int? autoKind;
}

/// An option as the Field draws tags: own ones in their colour.
class PeopleTagFilterChip extends StatelessWidget {
  const PeopleTagFilterChip({
    required this.option,
    this.selected = false,
    this.steadyWidth = false,
    this.maxWidth,
    super.key,
  });

  final PeopleTagFilterOption option;
  final bool selected;

  /// See [PersonTagChip.steadyWidth].
  final bool steadyWidth;

  /// The name takes a second line when it does not fit.
  final double? maxWidth;

  @override
  Widget build(BuildContext context) => option.autoKind == null
      ? PersonTagChip(
          glyph: option.glyph!,
          name: option.name,
          colorIndex: option.color!,
          selected: selected,
          steadyWidth: steadyWidth,
          large: true,
          maxWidth: maxWidth,
          maxNameLines: 2,
          appearance: PersonTagChipAppearance.field,
        )
      : AutoTagChip(
          name: option.name,
          selected: selected,
          steadyWidth: steadyWidth,
          large: true,
          appearance: PersonTagChipAppearance.field,
        );
}

/// Loads the viewer's tags, keeps them live and hands them to [builder]:
/// the chips of `ForwardTagPicker`, those above the recipient list and the
/// full-screen list of `showForwardTagsDialog` show the same tags.
class PeopleTagFilterOptions extends StatefulWidget {
  const PeopleTagFilterOptions({
    required this.activeIds,
    required this.onToggle,
    required this.builder,
    super.key,
  });

  final Set<String> activeIds;

  /// The tapped tag and its members (empty when it is being switched off).
  final void Function(String tagId, Iterable<String> memberIds) onToggle;

  final Widget Function(
    BuildContext context,
    List<PeopleTagFilterOption> options,
    ValueChanged<PeopleTagFilterOption> toggle,
  )
  builder;

  @override
  State<PeopleTagFilterOptions> createState() => _PeopleTagFilterOptionsState();
}

class _PeopleTagFilterOptionsState extends State<PeopleTagFilterOptions> {
  final PeopleTagsCase? _peopleTags = GetIt.I.isRegistered<PeopleTagsCase>()
      ? GetIt.I<PeopleTagsCase>()
      : null;
  StreamSubscription<void>? _subscription;

  /// Automatic tags whose members are being read: a second tap meanwhile must
  /// not switch the tag straight off again.
  final _reading = <String>{};

  @override
  void initState() {
    super.initState();
    final peopleTags = _peopleTags;
    if (peopleTags == null) return;
    _subscription = peopleTags.changes.listen((_) {
      if (mounted) setState(() {});
    });
    unawaited(peopleTags.ensureLoaded().catchError((Object _) {}));
    unawaited(peopleTags.loadAutoTags().catchError((Object _) {}));
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  Future<void> _toggle(PeopleTagFilterOption option) async {
    if (widget.activeIds.contains(option.id)) {
      widget.onToggle(option.id, const []);
      return;
    }
    final kind = option.autoKind;
    if (kind == null) {
      widget.onToggle(option.id, _peopleTags!.peopleInTag(option.id));
      return;
    }
    if (!_reading.add(option.id)) return;
    try {
      final members = await _peopleTags!.autoTagMembers(kind);
      if (mounted) widget.onToggle(option.id, members);
    } catch (error, stackTrace) {
      if (!mounted) return;
      showSnackBar(
        context,
        isError: true,
        text: L10n.of(context)!.errorGenericAction,
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      _reading.remove(option.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final peopleTags = _peopleTags;
    return widget.builder(
      context,
      [
        if (peopleTags != null) ...[
          for (final tag in peopleTags.tags)
            PeopleTagFilterOption(
              id: tag.id,
              name: tag.name,
              count: peopleTags.peopleInTag(tag.id).length,
              glyph: tag.glyph,
              color: tag.color,
            ),
          for (final tag in peopleTags.autoTags)
            if (tag.showInFilters)
              PeopleTagFilterOption(
                id: PeopleTagFilterOption.autoId(tag.kind),
                name: personAutoTagName(l10n, tag.kind),
                count: tag.count,
                autoKind: tag.kind,
              ),
        ],
      ],
      (option) => unawaited(_toggle(option)),
    );
  }
}
