import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_hidden_item.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../bloc/constellation_cubit.dart';
import 'field_hidden_items_sheet_frame.dart';

Future<void> showConstellationFieldHiddenSheet(
  BuildContext context, {
  required ConstellationCubit cubit,
}) {
  return showTenturaAdaptiveSheet<void>(
    context: context,
    builder: (_) => BlocProvider.value(
      value: cubit,
      child: const ConstellationFieldHiddenSheetBody(),
    ),
  );
}

class ConstellationFieldHiddenSheetBody extends StatefulWidget {
  const ConstellationFieldHiddenSheetBody({super.key});

  @override
  State<ConstellationFieldHiddenSheetBody> createState() =>
      _ConstellationFieldHiddenSheetBodyState();
}

class _ConstellationFieldHiddenSheetBodyState
    extends State<ConstellationFieldHiddenSheetBody> {
  static const _pageSize = 25;

  final _items = <ConstellationFieldHiddenItem>[];
  final _scrollController = ScrollController();
  var _loading = true;
  var _loadingMore = false;
  var _showing = false;
  String? _nextCursor;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_loadInitial());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _loadingMore || _nextCursor == null) {
      return;
    }
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 200) {
      unawaited(_loadMore());
    }
  }

  Future<void> _loadInitial() async {
    final hideCase = context.read<ConstellationCubit>().fieldHideCase;
    if (hideCase == null) {
      if (mounted) {
        setState(() => _loading = false);
      }
      return;
    }
    setState(() {
      _loading = true;
      _loadError = null;
      _items.clear();
      _nextCursor = null;
    });
    try {
      final batch = await hideCase.fetchHiddenItems();
      if (!mounted) {
        return;
      }
      setState(() {
        _items.addAll(batch);
        _loading = false;
        _nextCursor = batch.length >= _pageSize && batch.isNotEmpty
            ? batch.last.hiddenAt.toUtc().toIso8601String()
            : null;
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _loadError = error;
      });
    }
  }

  Future<void> _loadMore() async {
    final cursor = _nextCursor;
    final hideCase = context.read<ConstellationCubit>().fieldHideCase;
    if (cursor == null || hideCase == null || _loadingMore) {
      return;
    }
    setState(() => _loadingMore = true);
    try {
      final batch = await hideCase.fetchHiddenItems(cursor: cursor);
      if (!mounted) {
        return;
      }
      setState(() {
        final seen = {
          for (final item in _items) (item.targetKind, item.targetId),
        };
        for (final item in batch) {
          final key = (item.targetKind, item.targetId);
          if (seen.add(key)) {
            _items.add(item);
          }
        }
        _loadingMore = false;
        _nextCursor = batch.length >= _pageSize && batch.isNotEmpty
            ? batch.last.hiddenAt.toUtc().toIso8601String()
            : null;
      });
    } on Object {
      if (mounted) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _onShow(ConstellationFieldHiddenItem item) async {
    if (_showing) {
      return;
    }
    setState(() => _showing = true);
    final cubit = context.read<ConstellationCubit>();
    final ok = await cubit.showHiddenFieldItem(item);
    if (!mounted) {
      return;
    }
    setState(() {
      _showing = false;
      if (ok) {
        _items.removeWhere(
          (row) =>
              row.targetKind == item.targetKind &&
              row.targetId == item.targetId,
        );
      }
    });
  }

  String _authorLabel(ConstellationCubit cubit, String authorId) {
    final field = cubit.state.field;
    if (field == null) {
      return authorId;
    }
    for (final peer in field.peers) {
      if (peer.id == authorId) {
        return peer.displayName ?? authorId;
      }
    }
    return authorId;
  }

  IconData _kindIcon(ConstellationFieldTargetKind kind) =>
      switch (kind) {
        ConstellationFieldTargetKind.person => Icons.person_outline,
        ConstellationFieldTargetKind.post => Icons.article_outlined,
        ConstellationFieldTargetKind.request => Icons.assignment_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final cubit = context.read<ConstellationCubit>();
    return FieldHiddenItemsSheetFrame(
      title: l10n.constellationHiddenByYouTitle,
      emptyTitle: l10n.constellationHiddenByYouEmpty,
      loading: _loading,
      hasError: _loadError != null,
      controller: _scrollController,
      itemCount: _items.length,
      loadingMore: _loadingMore,
      fillHeight: true,
      itemBuilder: (context, index) {
        final item = _items[index];
        return HiddenItemRow(
          icon: _kindIcon(item.targetKind),
          title: item.title,
          subtitle: item.targetKind == ConstellationFieldTargetKind.person
              ? l10n.profile
              : _authorLabel(cubit, item.authorId),
          hiddenOn: l10n.constellationHiddenByYouHiddenOn(
            dateFormatDay(item.hiddenAt, locale: l10n.localeName),
          ),
          actionKey: TestIds.key(TestIds.constellationHiddenByYouShow),
          actionLabel: l10n.constellationHiddenByYouShow,
          onShow: _showing ? null : () => unawaited(_onShow(item)),
        );
      },
    );
  }
}
