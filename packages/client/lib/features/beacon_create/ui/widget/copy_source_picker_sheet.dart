import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/inbox/data/repository/inbox_repository.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/plain_text_preview.dart';

import '../../domain/use_case/copy_source_picker_case.dart';

/// Returns the selected source ID, or null if dismissed. Does not copy or
/// create anything; the composer owns what happens after selection.
Future<String?> showCopySourcePickerSheet(
  BuildContext context, {
  required BeaconKind kind,
}) {
  final services = GetIt.I;
  final picker = CopySourcePickerCase(
    services<MyWorkRepository>(),
    services<InboxRepository>(),
    services<PostsRepositoryPort>(),
  );
  final viewerId = services<AuthCubit>().state.currentAccountId;
  return showTenturaAdaptiveSheet<String>(
    context: context,
    limitCompactHeight: true,
    builder: (_) => _CopySourcePickerSheet(
      kind: kind,
      loadSources: () => picker.load(kind, viewerId: viewerId),
    ),
  );
}

/// The fact destination sheet performs a write and owns different grouping.
/// This picker instead composes the standard sheet, search, headers and rows
/// for read-only selection from the composer's source lists.
class _CopySourcePickerSheet extends StatefulWidget {
  const _CopySourcePickerSheet({required this.kind, required this.loadSources});

  final BeaconKind kind;
  final Future<List<CopySource>> Function() loadSources;

  @override
  State<_CopySourcePickerSheet> createState() => _CopySourcePickerSheetState();
}

class _CopySourcePickerSheetState extends State<_CopySourcePickerSheet> {
  late final _sources = widget.loadSources();
  String _query = '';

  String _label(L10n l10n, CopySource source) {
    final isPost = widget.kind == BeaconKind.post;
    final text = isPost
        ? postRootExcerptForPlainPreview(source.text)
        : source.text.trim();
    if (text.isNotEmpty) return text;
    if (!isPost) return l10n.beaconUntitled;
    return source.group == CopySourceGroup.drafts
        ? l10n.postDraftUntitled
        : l10n.postScreenTitle;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<CopySource>>(
    future: _sources,
    builder: (context, snapshot) {
      final l10n = L10n.of(context)!;
      final tt = context.tt;
      final sources = snapshot.data;
      final groups = <CopySourceGroup, List<Widget>>{};
      for (final source in sources ?? const <CopySource>[]) {
        final label = _label(l10n, source);
        if (!label.toLowerCase().contains(_query)) continue;
        (groups[source.group] ??= []).add(
          TenturaListRow(
            inset: TenturaListRowInset.none,
            title: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
            onTap: () => Navigator.of(context).pop(source.id),
          ),
        );
      }

      final header = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TenturaSheetHeader(title: l10n.copySourcePickerTitle),
          if (sources != null && sources.isNotEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
              child: TenturaSearchField(
                hintText: l10n.buttonSearch,
                onChanged: (value) => setState(() {
                  _query = value.trim().toLowerCase();
                }),
              ),
            ),
        ],
      );
      if (groups.isEmpty) {
        return TenturaSheetBody(
          header: header,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: tt.rowGap),
            child: switch (sources) {
              null when snapshot.hasError => Text(l10n.errorGenericAction),
              null => const Center(child: TenturaCircularProgress()),
              [] => TenturaEmptyState(
                icon: Icons.content_copy_outlined,
                title: widget.kind == BeaconKind.request
                    ? l10n.copySourcePickerNoRequests
                    : l10n.copySourcePickerNoPosts,
              ),
              _ => TenturaEmptyState(
                icon: Icons.search_off,
                title: l10n.capabilitySearchEmpty,
              ),
            },
          ),
        );
      }
      return TenturaSheetBody.sliver(
        header: header,
        scrollViewBuilder: (sliver) => CustomScrollView(
          shrinkWrap: true,
          slivers: [sliver],
        ),
        sliver: SliverList.list(
          children: [
            for (final group in CopySourceGroup.values)
              if (groups[group] case final rows?) ...[
                TenturaSectionHeader(
                  spacing: SectionSpacing.separated,
                  label: switch (group) {
                    CopySourceGroup.myActive => l10n.copySourcePickerMyActive,
                    CopySourceGroup.drafts => l10n.myWorkFilterDrafts,
                    CopySourceGroup.fromOthers =>
                      l10n.copySourcePickerFromOthers,
                    CopySourceGroup.archive => l10n.copySourcePickerArchive,
                  },
                ),
                ...rows,
              ],
          ],
        ),
      );
    },
  );
}
