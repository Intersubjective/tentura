import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

const _kRealtimePausedSnackDuration = Duration(seconds: 6);

/// Non-blocking app-root banner for offline (#513); paused live updates use a
/// floating SnackBar so controls do not jump (#1061).
class RealtimeStatusPresenter extends StatefulWidget {
  const RealtimeStatusPresenter({required this.child, super.key});

  final Widget child;

  @override
  State<RealtimeStatusPresenter> createState() =>
      _RealtimeStatusPresenterState();
}

class _RealtimeStatusPresenterState extends State<RealtimeStatusPresenter> {
  bool _pausedSnackShownThisEpisode = false;

  void _onRealtimeState(BuildContext context, RealtimeStatusState state) {
    final paused = state.showPausedBanner && !state.showConnectivityBanner;
    if (paused && !_pausedSnackShownThisEpisode) {
      _pausedSnackShownThisEpisode = true;
      showSnackBar(
        context,
        text: L10n.of(context)!.realtimeUpdatesPausedBanner,
        duration: _kRealtimePausedSnackDuration,
      );
    }
    if (state.phase == RealtimeConnectionPhase.authenticated &&
        !state.showPausedBanner) {
      _pausedSnackShownThisEpisode = false;
    }
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<RealtimeStatusCubit, RealtimeStatusState>(
        listenWhen: (previous, current) =>
            previous.showPausedBanner != current.showPausedBanner ||
            previous.showOfflineBanner != current.showOfflineBanner ||
            previous.showBackOnlineBanner != current.showBackOnlineBanner ||
            previous.phase != current.phase,
        listener: _onRealtimeState,
        child:
            BlocSelector<
              RealtimeStatusCubit,
              RealtimeStatusState,
              (
                bool,
                bool,
              )
            >(
              selector: (state) => (
                state.showOfflineBanner,
                state.showBackOnlineBanner,
              ),
              builder: (context, flags) {
                final showOffline = flags.$1;
                final showBackOnline = flags.$2;
                final showBanner = showOffline || showBackOnline;
                return Column(
                  children: [
                    if (showBanner)
                      _connectivityBanner(context, offline: showOffline),
                    Expanded(
                      child: MediaQuery.removePadding(
                        context: context,
                        removeTop: showBanner,
                        child: widget.child,
                      ),
                    ),
                  ],
                );
              },
            ),
      );

  Widget _connectivityBanner(BuildContext context, {required bool offline}) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: SafeArea(
        bottom: false,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: tt.border)),
          ),
          child: Semantics(
            container: true,
            liveRegion: true,
            child: TenturaNotice.bar(
              tone: offline ? TenturaTone.warn : TenturaTone.good,
              icon: offline ? null : Icons.cloud_done_outlined,
              leading: offline
                  ? SizedBox.square(
                      dimension: tt.iconSize,
                      child: TenturaCircularProgress(
                        strokeWidth: 2,
                        color: tt.warn,
                      ),
                    )
                  : null,
              message: offline
                  ? l10n.connectivityOfflineBanner
                  : l10n.connectivityBackOnlineBanner,
            ),
          ),
        ),
      ),
    );
  }
}
