import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_hidden_item.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/use_case/constellation_field_hide_case.dart';
import '../bloc/constellation_cubit.dart';
import 'constellation_field_item_actions.dart';
import 'field_hidden_items_sheet_frame.dart';

Future<void> showConstellationFieldHiddenSheet(
  BuildContext context, {
  ConstellationCubit? cubit,
  ConstellationFieldHideCase? hideCase,
}) {
  return showTenturaAdaptiveSheet<void>(
    context: context,
    builder: (_) => ConstellationFieldHiddenSheetBody(
      hideCase: hideCase ?? cubit?.fieldHideCase,
      cubit: cubit,
    ),
  );
}

class ConstellationFieldHiddenSheetBody extends StatefulWidget {
  const ConstellationFieldHiddenSheetBody({
    this.hideCase,
    this.cubit,
    super.key,
  });
  final ConstellationFieldHideCase? hideCase;
  final ConstellationCubit? cubit;

  @override
  State<ConstellationFieldHiddenSheetBody> createState() =>
      _ConstellationFieldHiddenSheetBodyState();
}

class _ConstellationFieldHiddenSheetBodyState
    extends State<ConstellationFieldHiddenSheetBody> {
  static const _pageSize = 25;

  final _scrollController = ScrollController();
  ConstellationFieldHideCase? _hides;
  StreamSubscription<void>? _changes;
  Timer? _ticker;
  var _loading = true;
  // The unbounded server response already has the stable (time,kind,id)
  // order. Page locally: a timestamp-only cursor would skip simultaneous rows.
  int _cursor = _pageSize;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _hides =
        widget.hideCase ??
        widget.cubit?.fieldHideCase ??
        context.read<ConstellationCubit?>()?.fieldHideCase;
    _changes = _hides?.changes.listen((_) => _update());
    unawaited(_load());
  }

  Future<void> _load() async {
    await _hides?.refresh();
    _loading = false;
    _update();
  }

  void _update() {
    if (!mounted) return;
    _ticker?.cancel();
    if (_hides?.items.any((item) => item.expiresAt != null) ?? false) {
      _ticker = Timer(const Duration(minutes: 1), _update);
    }
    setState(() {});
  }

  @override
  void dispose() {
    _ticker?.cancel();
    unawaited(_changes?.cancel());
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.extentAfter < 200 &&
        _cursor < (_hides?.items.length ?? 0)) {
      setState(() => _cursor += _pageSize);
    }
  }

  String _term(L10n l10n, DateTime? expiresAt) {
    if (expiresAt == null) return l10n.hideRequestForever;
    final left = expiresAt.difference(_hides!.now);
    if (left.inDays >= 1) return l10n.hideDaysLeft(left.inDays);
    if (left.inHours >= 1) return l10n.hideHoursLeft(left.inHours);
    return l10n.hideMinutesLeft(left.inMinutes < 1 ? 1 : left.inMinutes);
  }

  String _authorLabel(String authorId) {
    final field =
        (widget.cubit ?? context.read<ConstellationCubit?>())?.state.field;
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

  IconData _kindIcon(ConstellationFieldTargetKind kind) => switch (kind) {
    ConstellationFieldTargetKind.person => Icons.person_outline,
    ConstellationFieldTargetKind.post => Icons.article_outlined,
    ConstellationFieldTargetKind.request => Icons.assignment_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final items =
        _hides?.items.take(_cursor).toList() ??
        const <ConstellationFieldHiddenItem>[];
    return FieldHiddenItemsSheetFrame(
      title: l10n.constellationHiddenByYouTitle,
      emptyTitle: l10n.constellationHiddenByYouEmpty,
      loading: _loading,
      hasError: _hides?.failed ?? false,
      controller: _scrollController,
      itemCount: items.length,
      fillHeight: true,
      itemBuilder: (context, index) {
        final item = items[index];
        final request = item.targetKind == ConstellationFieldTargetKind.request;
        final date = l10n.constellationHiddenByYouHiddenOn(
          dateFormatDay(item.hiddenAt, locale: l10n.localeName),
        );
        return HiddenItemRow(
          icon: _kindIcon(item.targetKind),
          title: item.title,
          subtitle: item.targetKind == ConstellationFieldTargetKind.person
              ? l10n.profile
              : item.authorName ?? _authorLabel(item.authorId),
          hiddenOn: request ? '$date · ${_term(l10n, item.expiresAt)}' : date,
          stackAction: request,
          actionKey: TestIds.key(TestIds.constellationHiddenByYouShow),
          actionLabel: request
              ? l10n.constellationShowAgain
              : l10n.constellationHiddenByYouShow,
          onShow: _hides!.pending(item.targetKind.wireValue, item.targetId)
              ? null
              : () => unawaited(
                  hideFieldItem(
                    context,
                    hideCase: _hides,
                    beaconId: item.targetId,
                    targetKind: item.targetKind,
                    restore: true,
                  ),
                ),
        );
      },
    );
  }
}
