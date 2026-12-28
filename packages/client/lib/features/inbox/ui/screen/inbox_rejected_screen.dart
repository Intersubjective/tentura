import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/inbox_cubit.dart';
import 'inbox_screen.dart';
import '../widget/activity_archive_scaffold.dart';
import '../widget/activity_filter_pane.dart';
import '../widget/inbox_watchlist_row.dart';

@RoutePage()
class InboxRejectedScreen extends StatelessWidget implements AutoRouteWrapper {
  const InboxRejectedScreen({super.key});

  @override
  Widget wrappedRoute(BuildContext context) =>
      BlocSelector<AuthCubit, AuthState, String>(
        bloc: GetIt.I<AuthCubit>(),
        selector: (state) => state.currentAccountId,
        builder: (_, accountId) => BlocProvider(
          key: ValueKey(accountId),
          create: (_) {
            final cubit = InboxCubit(userId: accountId);
            unawaited(cubit.fetch());
            return cubit;
          },
          child: this,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final inboxCubit = context.read<InboxCubit>();

    return ActivityArchiveScaffold(
      section: ActivitySection.rejected,
      title: l10n.inboxRejectedTitle,
      leading: const BackButton(),
      onSection: (section) =>
          unawaited(switchActivitySection(context, section)),
      body: (context, {required hasFilterPane}) =>
          BlocBuilder<InboxCubit, InboxState>(
            buildWhen: (_, c) => c.isSuccess || c.isLoading,
            builder: (_, state) {
              if (state.isLoading && !state.projectionLoaded) {
                return const Center(
                  child: TenturaCircularProgress(adaptive: true),
                );
              }
              final items = state.rejected;
              if (items.isEmpty) {
                return TenturaEmptyState(
                  icon: Icons.archive_outlined,
                  title: l10n.inboxTabRejectedEmpty,
                  body: l10n.inboxRejectedEmptyHint,
                );
              }
              return RefreshIndicator.adaptive(
                onRefresh: inboxCubit.fetch,
                child: ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.symmetric(vertical: tt.rowGap),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => SizedBox(height: tt.rowGap),
                  itemBuilder: (_, i) {
                    final item = items[i];
                    return InboxWatchlistRow(
                      key: ValueKey(item.beaconId),
                      item: item,
                      onOpenBeacon: () => context.router.push(
                        BeaconViewRoute(
                          id: item.beaconId,
                          entry: kBeaconEntryInbox,
                        ),
                      ),
                      onTap: item.beacon?.viewerCanForward == true
                          ? () => context.router.push(
                              ForwardBeaconRoute(beaconId: item.beaconId),
                            )
                          : null,
                      onMoveToInbox: () => inboxCubit.unreject(item.beaconId),
                      showCtaRow: false,
                      showForwardCta: false,
                    );
                  },
                ),
              );
            },
          ),
    );
  }
}
