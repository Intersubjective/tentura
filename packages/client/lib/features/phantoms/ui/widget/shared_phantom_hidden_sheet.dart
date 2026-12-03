import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

Future<void> showSharedPhantomHiddenSheet(
  BuildContext context, {
  required ConstellationCubit cubit,
}) {
  return showTenturaAdaptiveSheet<void>(
    context: context,
    builder: (_) => BlocProvider.value(
      value: cubit,
      child: const _SharedPhantomHiddenSheetBody(),
    ),
  );
}

class _SharedPhantomHiddenSheetBody extends StatefulWidget {
  const _SharedPhantomHiddenSheetBody();

  @override
  State<_SharedPhantomHiddenSheetBody> createState() =>
      _SharedPhantomHiddenSheetBodyState();
}

class _SharedPhantomHiddenSheetBodyState
    extends State<_SharedPhantomHiddenSheetBody> {
  var _loading = true;
  var _showing = false;
  Object? _loadError;
  List<SharedPhantomHiddenEntry> _items = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final port = GetIt.I<PhantomRepositoryPort>();
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final items = await port.fetchHiddenSharedEntries();
      if (!mounted) {
        return;
      }
      setState(() {
        _items = items;
        _loading = false;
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

  Future<void> _onShow(String phantomId) async {
    if (_showing) {
      return;
    }
    setState(() => _showing = true);
    final cubit = context.read<ConstellationCubit>();
    final ok = await cubit.unhideSharedPlaceholder(phantomId);
    if (!mounted) {
      return;
    }
    setState(() {
      _showing = false;
      if (ok) {
        _items = [
          for (final item in _items)
            if (item.id != phantomId) item,
        ];
      }
    });
    if (!ok && mounted) {
      showSnackBar(
        context,
        text: L10n.of(context)!.errorGenericAction,
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final media = MediaQuery.of(context);
    final maxHeight = media.size.height * 0.85;

    Widget body;
    if (_loading) {
      body = const Center(child: TenturaCircularProgress());
    } else if (_loadError != null) {
      body = TenturaEmptyState(
        icon: Icons.error_outline,
        title: l10n.errorGenericAction,
      );
    } else if (_items.isEmpty) {
      body = TenturaEmptyState(
        icon: Icons.visibility_off_outlined,
        title: l10n.sharedPlaceholderHiddenEmpty,
      );
    } else {
      body = ListView.separated(
        padding: EdgeInsets.fromLTRB(
          tt.screenHPadding,
          tt.tightGap,
          tt.screenHPadding,
          media.padding.bottom + tt.rowGap,
        ),
        itemCount: _items.length,
        separatorBuilder: (_, _) => SizedBox(height: tt.tightGap),
        itemBuilder: (context, index) {
          final item = _items[index];
          return Card(
            child: Padding(
              padding: tt.cardPadding,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.person_outline,
                    size: tt.iconSize,
                    color: tt.textMuted,
                  ),
                  SizedBox(width: tt.avatarTextGap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          item.displayName,
                          style: TenturaText.bodyMedium(tt.text),
                        ),
                        Text(
                          l10n.sharedPlaceholderAttribution(
                            item.ownerDisplayName,
                            0,
                          ),
                          style: TenturaText.bodySmall(tt.textMuted),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _showing
                        ? null
                        : () => unawaited(_onShow(item.id)),
                    child: Text(l10n.constellationShowAgain),
                  ),
                ],
              ),
            ),
          );
        },
      );
    }

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
            child: Text(
              l10n.sharedPlaceholderHiddenTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          SizedBox(height: tt.rowGap),
          Flexible(child: body),
        ],
      ),
    );
  }
}
