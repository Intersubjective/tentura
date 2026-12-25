import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/beacon_detail_path.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/copy_text_to_clipboard.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../bloc/my_facts_cubit.dart';
import '../message/beacon_room_fact_messages.dart';
import '../widget/fact_tile.dart';

/// «My facts»: the viewer's saved facts, with open, copy and remove.
@RoutePage()
class MyFactsScreen extends StatefulWidget implements AutoRouteWrapper {
  const MyFactsScreen({super.key});

  @override
  Widget wrappedRoute(BuildContext context) => BlocProvider(
    create: (_) {
      final cubit = MyFactsCubit(threadsCase: GetIt.I<BeaconThreadsCase>());
      unawaited(cubit.load());
      return cubit;
    },
    child: this,
  );

  @override
  State<MyFactsScreen> createState() => _MyFactsScreenState();
}

class _MyFactsScreenState extends State<MyFactsScreen> {
  bool _covered = false;

  /// Facts change in the chats opened from here, so reload on return. A page
  /// on top stops this one's tickers; a menu over it does not.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = !TickerMode.valuesOf(context).enabled;
    if (_covered && !covered) unawaited(context.read<MyFactsCubit>().load());
    _covered = covered;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return HomeRailFrame(
      selectedTab: HomeTab.me,
      child: Scaffold(
        appBar: TenturaTopBar.of(
          context,
          leading: const AutoLeadingWithFallback(fallbackPath: kPathProfile),
          title: Text(l10n.myFactsTitle),
        ),
        body: SafeArea(
          child: BlocBuilder<MyFactsCubit, MyFactsState>(
            builder: (context, state) {
              if (state.isLoading) {
                return const Center(child: TenturaCircularProgress());
              }
              if (state.error case final error?) {
                return ScreenLoadErrorPanel(
                  details: describeScreenLoadError(error: error, l10n: l10n),
                  onRetry: () => unawaited(context.read<MyFactsCubit>().load()),
                );
              }
              if (state.facts.isEmpty) {
                return TenturaEmptyState(
                  icon: Icons.fact_check_outlined,
                  title: l10n.myFactsEmptyTitle,
                  body: l10n.myFactsEmptyBody,
                );
              }
              return TenturaContentColumn(
                child: ListView.builder(
                  itemCount: state.facts.length,
                  itemBuilder: (context, index) =>
                      _SavedFactEntry(state.facts[index]),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SavedFactEntry extends StatelessWidget {
  const _SavedFactEntry(this.fact);

  final BeaconSavedFact fact;

  bool get _isPost => fact.beaconKind == BeaconKind.post.value;

  Future<void> _open(BuildContext context, String beaconId) =>
      context.router.root.navigatePath(
        beaconDetailPathFor(
          beaconId,
          isPost: _isPost,
          queryParameters: {kQueryFocusFact: fact.factCardId},
        ),
      );

  Future<void> _copy(BuildContext context, String text) async {
    if (!await copyTextToClipboard(text) || !context.mounted) return;
    showSnackBar(
      context,
      text: const BeaconFactCopiedMessage().toL10n(
        L10n.of(context)!.localeName,
      ),
    );
  }

  Future<void> _remove(BuildContext context) async {
    try {
      await context.read<MyFactsCubit>().unsave(fact.factCardId);
    } on Object catch (e, st) {
      if (!context.mounted) return;
      showSnackBar(
        context,
        isError: true,
        text: L10n.of(context)!.errorGenericAction,
        error: e,
        stackTrace: st,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final remove = (
      label: l10n.beaconRoomFactCardActionUnsave,
      onPressed: () => unawaited(_remove(context)),
    );
    final beaconId = fact.beaconId;
    final text = fact.factText;
    if (!fact.available || beaconId == null || text == null) {
      return FactTile(text: null, unavailableRemove: remove);
    }
    return FactTile(
      text: text,
      attachments: parseRoomMessageAttachmentsJson(fact.attachmentsJson ?? ''),
      origin: _isPost ? l10n.myFactsFromPost : l10n.myFactsFromRequest,
      onTap: () => unawaited(_open(context, beaconId)),
      menu: [
        (
          label: l10n.beaconRoomFactCardActionCopy,
          onPressed: () => unawaited(_copy(context, text)),
        ),
        remove,
      ],
    );
  }
}
