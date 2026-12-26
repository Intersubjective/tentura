import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/features/auth/domain/use_case/auth_case.dart';

import '../../domain/use_case/notification_offer_case.dart';
import '../bloc/fcm_cubit.dart';
import 'notification_explain_sheet.dart';

/// Opens the explain sheet when [NotificationOfferCase] says it is time.
class NotificationOfferHost extends StatefulWidget {
  const NotificationOfferHost({
    required this.navigatorKey,
    required this.child,
    super.key,
  });

  final GlobalKey<NavigatorState> navigatorKey;

  final Widget child;

  @override
  State<NotificationOfferHost> createState() => _NotificationOfferHostState();
}

class _NotificationOfferHostState extends State<NotificationOfferHost> {
  final _offers = GetIt.I<NotificationOfferCase>();

  late final StreamSubscription<String> _accountSub;

  late final StreamSubscription<NotificationOfferTrigger> _momentSub;

  String _accountId = '';

  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Every new account value is a session: an app start or a sign-in.
    _accountSub = GetIt.I<AuthCase>().currentAccountChanges().distinct().listen(
      (accountId) {
        _accountId = accountId;
        if (accountId.isEmpty) return;
        unawaited(
          _offer(() => _offers.startSession(accountId: accountId)),
        );
      },
    );
    _momentSub = _offers.moments.listen((trigger) {
      final accountId = _accountId;
      if (accountId.isEmpty) return;
      unawaited(
        _offer(
          () => _offers.claimOffer(accountId: accountId, trigger: trigger),
        ),
      );
    });
  }

  @override
  void dispose() {
    unawaited(_accountSub.cancel());
    unawaited(_momentSub.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;

  Future<void> _offer(Future<bool> Function() claim) async {
    if (_busy) return;
    _busy = true;
    try {
      await _untilNoPopup();
      if (!mounted || !await claim() || !mounted) return;
      final context = widget.navigatorKey.currentState?.overlay?.context;
      if (context == null || !context.mounted) return;
      await showNotificationExplainSheet(context, GetIt.I<FcmCubit>());
    } finally {
      _busy = false;
    }
  }

  /// The action may still have its own dialog open, or be about to navigate:
  /// a sheet opened now would be closed with it.
  Future<void> _untilNoPopup() async {
    while (mounted) {
      await WidgetsBinding.instance.endOfFrame;
      Route<dynamic>? top;
      widget.navigatorKey.currentState?.popUntil((route) {
        top = route;
        return true;
      });
      final popup = top;
      if (popup is! PopupRoute<dynamic>) return;
      await popup.completed;
    }
  }
}
