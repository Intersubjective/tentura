import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

/// Every tag at once: the title, «Clear all» and «Select all», the tags the
/// caller draws, and the way to «Manage tags». The Field shows it in a sheet;
/// the Forward picker fills the screen with it and pins «Done» under it.
class AllTagsView extends StatelessWidget {
  const AllTagsView({
    required this.chips,
    required this.onClearAll,
    required this.onSelectAll,
    this.onDone,
    this.scrollKey,
    this.clearAllKey,
    this.selectAllKey,
    this.doneKey,
    super.key,
  });

  static const manageKey = Key('constellation-tags-manage');

  /// The wrapped tags, with their own selection.
  final Widget chips;

  /// `null` when nothing is selected.
  final VoidCallback? onClearAll;

  /// `null` when everything is selected.
  final VoidCallback? onSelectAll;

  /// Set when the view fills the screen: pins a header with a close button
  /// and «Done» around the scrolling tags.
  final VoidCallback? onDone;

  final Key? scrollKey;
  final Key? clearAllKey;
  final Key? selectAllKey;
  final Key? doneKey;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final onDone = this.onDone;
    final scroll = SingleChildScrollView(
      key: scrollKey,
      child: Padding(
        padding: onDone == null
            ? EdgeInsets.all(tt.screenHPadding)
            : EdgeInsets.symmetric(horizontal: tt.screenHPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (onDone == null) ...[
              Text(
                l10n.constellationTagsSheetTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              SizedBox(height: tt.sectionGap),
            ],
            Wrap(
              spacing: tt.iconTextGap * 2,
              runSpacing: tt.tightGap,
              children: [
                TextButton(
                  key: clearAllKey,
                  onPressed: onClearAll,
                  child: Text(l10n.constellationTagsClearAll),
                ),
                TextButton(
                  key: selectAllKey,
                  onPressed: onSelectAll,
                  child: Text(l10n.constellationTagsSelectAll),
                ),
              ],
            ),
            SizedBox(height: tt.rowGap),
            chips,
            SizedBox(height: tt.sectionGap),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: manageKey,
                onPressed: () {
                  Navigator.of(context).pop();
                  unawaited(GetIt.I<AppNavigator>().openPeopleTags());
                },
                child: Text(l10n.constellationTagsManage),
              ),
            ),
          ],
        ),
      ),
    );
    if (onDone == null) return scroll;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TenturaSheetHeader(
          title: l10n.constellationTagsSheetTitle,
          onClose: onDone,
        ),
        Expanded(child: scroll),
        const TenturaHairlineDivider(),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tt.screenHPadding,
            vertical: tt.rowGap,
          ),
          child: TenturaSheetActions(
            primaryKey: doneKey,
            primaryLabel: l10n.peopleTagsFilterDone,
            onPrimary: onDone,
          ),
        ),
      ],
    );
  }
}
