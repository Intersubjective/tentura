import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/snack_bar_clearance.dart';

/// The paused notice floats over the current screen without moving its content
/// (#1061). It follows realtime state, not the transient snack queue (which is
/// intentionally cleared by navigation and other feedback).
class RealtimeStatusPresenter extends StatelessWidget {
  const RealtimeStatusPresenter({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<RealtimeStatusCubit, RealtimeStatusState>(
        buildWhen: (previous, current) =>
            previous.showPausedBanner != current.showPausedBanner ||
            previous.showOfflineBanner != current.showOfflineBanner ||
            previous.showBackOnlineBanner != current.showBackOnlineBanner,
        builder: (context, state) {
          final showConnectivity = state.showConnectivityBanner;
          return Column(
            children: [
              if (showConnectivity)
                _connectivityBanner(context, offline: state.showOfflineBanner),
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: showConnectivity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      child,
                      if (state.showPausedBanner && !showConnectivity)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: _pausedNotice(context),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      );

  Widget _pausedNotice(BuildContext context) {
    final message = L10n.of(context)!.realtimeUpdatesPausedBanner;
    return ListenableBuilder(
      listenable: snackBarClearanceChanges,
      builder: (context, child) => SafeArea(
        top: false,
        minimum: EdgeInsets.only(bottom: snackBarBottomClearance()),
        child: child ?? const SizedBox.shrink(),
      ),
      child: IgnorePointer(
        child: Semantics(
          container: true,
          liveRegion: true,
          label: message,
          // This status is not dismissible and does not own the messenger.
          excludeSemantics: true,
          child: SnackBar(
            animation: kAlwaysCompleteAnimation,
            behavior: SnackBarBehavior.floating,
            dismissDirection: DismissDirection.none,
            showCloseIcon: false,
            content: Text(message),
          ),
        ),
      ),
    );
  }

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
