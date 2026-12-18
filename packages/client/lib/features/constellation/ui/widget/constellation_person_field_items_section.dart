import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/features/profile_view/domain/port/person_shared_context_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/entity/constellation_field_target_kind.dart';
import '../../domain/entity/constellation_person_field_item.dart';
import '../../domain/use_case/constellation_person_field_items_case.dart';
import '../bloc/constellation_cubit.dart';

/// Server-backed Requests and Posts for the Field person panel (#255 l9k5.10).
class ConstellationPersonFieldItemsSection extends StatefulWidget {
  const ConstellationPersonFieldItemsSection({
    required this.personId,
    super.key,
  });

  final String personId;

  @visibleForTesting
  static Key personItemUnreadGlowKey(String beaconId) =>
      Key('constellation.person_items.row.glow.$beaconId');

  @override
  State<ConstellationPersonFieldItemsSection> createState() =>
      _ConstellationPersonFieldItemsSectionState();
}

class _ConstellationPersonFieldItemsSectionState
    extends State<ConstellationPersonFieldItemsSection> {
  static const _debounce = Duration(milliseconds: 300);

  var _bucket = ConstellationPersonFieldBucket.active;
  final _search = TextEditingController();
  Timer? _debounceTimer;
  var _query = '';
  var _pendingQuery = '';
  var _loading = false;
  var _loadingMore = false;
  Object? _error;
  var _generation = 0;
  final _shared = <String, String>{};
  final _items =
      <(ConstellationFieldTargetKind, String), ConstellationPersonFieldItem>{};
  String? _nextCursor;
  var _counts = emptyConstellationPersonFieldItemsPage.counts;
  var _initialized = false;

  @override
  void initState() {
    super.initState();
    _search.addListener(_onSearchChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      unawaited(_reload(reset: true));
    }
  }

  @override
  void didUpdateWidget(ConstellationPersonFieldItemsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.personId != widget.personId) {
      unawaited(_reload(reset: true));
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    final next = _search.value.committedSearchText?.trim();
    if (next == null || next == _pendingQuery) return;
    _pendingQuery = next;
    _debounceTimer?.cancel();
    if (next == _query) return;
    _debounceTimer = Timer(_debounce, () {
      _query = next;
      unawaited(_reload(reset: true));
    });
  }

  ConstellationPersonFieldItemsCase? get _case =>
      context.read<ConstellationCubit>().personFieldItemsCase;

  Future<void> _reload({required bool reset}) async {
    final case_ = _case;
    if (case_ == null || !mounted) {
      return;
    }
    // A previous page or person may finish after a new selection or refresh.
    final generation = ++_generation;
    setState(() {
      _loading = reset;
      _loadingMore = !reset;
      _error = null;
      if (reset) {
        _shared.clear();
        _items.clear();
        _counts = emptyConstellationPersonFieldItemsPage.counts;
        _nextCursor = null;
      }
    });
    try {
      final shared = reset ? GetIt.I.maybeGet<PersonSharedContextPort>() : null;
      final (contexts, page) = await (
        shared?.fetchSharedContexts(widget.personId) ??
            Future.value(const <PersonSharedContext>[]),
        case_.fetch(
          personId: widget.personId,
          bucket: _bucket,
          query: _query,
          cursor: _nextCursor,
        ),
      ).wait;
      if (!mounted || generation != _generation) {
        return;
      }
      setState(() {
        _counts = page.counts;
        _nextCursor = page.nextCursor;
        for (final row in contexts) {
          _shared[row.beaconId] = row.title;
        }
        for (final item in page.items) {
          _items[(item.kind, item.id)] = item;
        }
        _loading = false;
        _loadingMore = false;
      });
    } on Object catch (error) {
      if (!mounted || generation != _generation) {
        return;
      }
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = error;
      });
    }
  }

  void _onTabChanged(int index) {
    final bucket = ConstellationPersonFieldBucket.values[index];
    if (bucket == _bucket) {
      return;
    }
    setState(() => _bucket = bucket);
    unawaited(_reload(reset: true));
  }

  Future<void> _openItem(String id) async {
    final field = context.read<ConstellationCubit>()..openedFieldBeacon(id);
    if (field.requestById(id) == null && field.postById(id) == null) {
      await GetIt.I<AppNavigator>().openBeacon(id);
      return;
    }
    field.selectRequest(id);
  }

  Future<void> _toggleHidden(ConstellationPersonFieldItem item) async {
    final cubit = context.read<ConstellationCubit>();
    final hiddenTab = _bucket == ConstellationPersonFieldBucket.hidden;
    final ok = hiddenTab
        ? await cubit.showAgainBeaconFromPersonPanel(
            targetKind: item.kind,
            beaconId: item.id,
            title: item.label,
            authorId: item.authorId,
          )
        : await cubit.hideBeaconFromPersonPanel(
            targetKind: item.kind,
            beaconId: item.id,
          );
    if (!mounted || !ok) {
      return;
    }
    await _reload(reset: true);
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<ConstellationCubit, ConstellationState>(
        listenWhen: (previous, current) =>
            current.status is StateIsSuccess &&
            current.loadError == null &&
            (previous.status is StateIsLoading ||
                previous.field?.loadedAt != current.field?.loadedAt),
        listener: (_, _) => unawaited(_reload(reset: true)),
        child: _buildWork(context),
      );

  Widget _buildWork(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final theme = Theme.of(context);
    final tabIndex = ConstellationPersonFieldBucket.values.indexOf(_bucket);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_shared.isNotEmpty) ...[
          Text(
            l10n.constellationPersonSharedTitle,
            style: TenturaText.title(tt.text),
          ),
          SizedBox(height: tt.rowGap),
          for (final row in _shared.entries)
            _row(ConstellationFieldTargetKind.request, row.key, row.value),
          Text(
            l10n.constellationPersonSharedCaption,
            style: TenturaText.status(tt.textMuted),
          ),
          if (_shared.length == 20)
            TextButton(
              onPressed: () =>
                  GetIt.I<AppNavigator>().openProfile(widget.personId),
              child: Text(l10n.constellationPersonSharedMore),
            ),
          SizedBox(height: tt.sectionGap),
        ],
        TenturaUnderlineTabs(
          key: const Key('constellation.person_items.tabs'),
          tabs: [
            l10n.constellationPersonItemsActive,
            l10n.constellationPersonItemsClosed,
            l10n.constellationPersonItemsHidden,
          ],
          selectedIndex: tabIndex,
          onChanged: _onTabChanged,
          badges: [_counts.active, _counts.closed, _counts.hidden],
          countStyle: TenturaTabCountStyle.plainText,
          tabIds: const [
            'constellation.person_items.tab.active',
            'constellation.person_items.tab.closed',
            'constellation.person_items.tab.hidden',
          ],
        ),
        SizedBox(height: tt.rowGap),
        ValueListenableBuilder(
          valueListenable: _search,
          builder: (context, value, _) => SearchBar(
            key: TestIds.key(TestIds.constellationPersonItemsSearch),
            controller: _search,
            hintText: l10n.constellationPersonItemsSearchHint,
            leading: const Icon(Icons.search),
            trailing: [
              if (value.text.isNotEmpty)
                IconButton(
                  tooltip: l10n.constellationSearchClear,
                  onPressed: () {
                    _search.clear();
                    _debounceTimer?.cancel();
                    _query = '';
                    unawaited(_reload(reset: true));
                  },
                  icon: const Icon(Icons.clear),
                ),
            ],
          ),
        ),
        SizedBox(height: tt.rowGap),
        if (_loading)
          Padding(
            padding: EdgeInsets.symmetric(vertical: tt.rowGap),
            child: const Center(child: TenturaCircularProgress()),
          )
        else if (_error != null)
          Text(
            l10n.errorGenericAction,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          )
        else if (_items.isEmpty)
          Text(
            l10n.constellationPersonItemsEmpty,
            key: const Key('constellation.person_items.empty'),
            style: theme.textTheme.bodySmall,
          )
        else
          for (final item in _items.values)
            if (item.kind != ConstellationFieldTargetKind.request ||
                !_shared.containsKey(item.id))
              _row(
                item.kind,
                item.id,
                item.label,
                activity: item.lastActivityAt,
              ),
        if (!_loading && _nextCursor != null) ...[
          SizedBox(height: tt.tightGap),
          OutlinedButton(
            key: TestIds.key(TestIds.constellationPersonItemsLoadMore),
            onPressed: _loadingMore
                ? null
                : () => unawaited(_reload(reset: false)),
            child: _loadingMore
                ? const TenturaCircularProgress()
                : Text(l10n.constellationPersonItemsLoadMore),
          ),
        ],
      ],
    );
  }

  Widget _row(
    ConstellationFieldTargetKind kind,
    String id,
    String label, {
    DateTime? activity,
  }) {
    // A shared Request can still be managed when it belongs to this page.
    final authored = _items[(kind, id)];
    return Padding(
      padding: EdgeInsets.only(bottom: context.tt.tightGap),
      child: _PersonFieldItemRow(
        id: id,
        kind: kind,
        label: label,
        activity: activity,
        showAgain: _bucket == ConstellationPersonFieldBucket.hidden,
        onOpen: () => unawaited(_openItem(id)),
        onToggleHidden: authored == null
            ? null
            : () => unawaited(_toggleHidden(authored)),
      ),
    );
  }
}

class _PersonFieldItemRow extends StatelessWidget {
  const _PersonFieldItemRow({
    required this.id,
    required this.kind,
    required this.label,
    required this.activity,
    required this.showAgain,
    required this.onOpen,
    required this.onToggleHidden,
  });

  final String id;
  final ConstellationFieldTargetKind kind;
  final String label;
  final DateTime? activity;
  final bool showAgain;
  final VoidCallback onOpen;
  final VoidCallback? onToggleHidden;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    final isUnread = context.select<ConstellationCubit, bool>(
      (cubit) => cubit.unreadFieldBeaconIds().contains(id),
    );
    final cover = context.select<ConstellationCubit, ImageEntity?>((cubit) {
      final field = cubit.state.field;
      return switch (kind) {
        ConstellationFieldTargetKind.person => null,
        ConstellationFieldTargetKind.request =>
          field?.requests.firstWhereOrNull((r) => r.id == id)?.coverThumb,
        ConstellationFieldTargetKind.post =>
          field?.posts.firstWhereOrNull((p) => p.id == id)?.coverThumb,
      };
    });
    final icon = kind == ConstellationFieldTargetKind.post
        ? Icons.article_outlined
        : Icons.assignment_outlined;

    final fallback = Icon(icon, size: tt.iconSize);
    final surfaceColor = theme.colorScheme.surfaceContainerLow;
    final fillColor = isUnread
        ? Color.alphaBlend(
            tt.attentionHighlight.withValues(alpha: 0.08),
            surfaceColor,
          )
        : surfaceColor;

    return Material(
      key: isUnread
          ? ConstellationPersonFieldItemsSection.personItemUnreadGlowKey(
              id,
            )
          : null,
      color: fillColor,
      elevation: isUnread ? 3 : 0,
      shadowColor: isUnread
          ? tt.attentionHighlight.withValues(alpha: 0.45)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(tt.cardRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(tt.cardRadius),
        child: Padding(
          padding: tt.cardPadding,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (cover == null)
                fallback
              else
                SizedBox.square(
                  dimension: tt.iconSize,
                  child: TenturaPhoto(
                    image: switch (cover.imageBytes) {
                      final bytes? => MemoryImage(bytes),
                      null => serverImageProvider(
                        Beacon.empty.urlForImage(cover),
                      ),
                    },
                    radius: TenturaRadii.thumbnail,
                    errorBuilder: (_, _, _) => fallback,
                  ),
                ),
              SizedBox(width: tt.iconTextGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      label,
                      key: Key('constellation.person_items.row.$id'),
                      style: theme.textTheme.bodyMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (activity case final date?) ...[
                      SizedBox(height: tt.tightGap),
                      Text(
                        dateFormatDay(
                          date,
                          locale: l10n.localeName,
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onToggleHidden case final toggle?) ...[
                SizedBox(width: tt.tightGap),
                TenturaTextAction(
                  label: showAgain
                      ? l10n.constellationShowAgain
                      : l10n.constellationHideFromField,
                  onPressed: toggle,
                  minInteractive: true,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
