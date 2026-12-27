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

/// One signed-in account value. An offer belongs to the session that asked for
/// it and is dropped once another one begins.
class _Session {
  _Session(this.accountId);

  final String accountId;

  bool busy = false;
}

class _NotificationOfferHostState extends State<NotificationOfferHost> {
  final _offers = GetIt.I<NotificationOfferCase>();

  late final StreamSubscription<String> _accountSub;

  late final StreamSubscription<NotificationOfferTrigger> _momentSub;

  _Session _session = _Session('');

  @override
  void initState() {
    super.initState();
    // Every new account value is a session: an app start or a sign-in.
    _accountSub = GetIt.I<AuthCase>().currentAccountChanges().distinct().listen(
      (accountId) {
        final session = _session = _Session(accountId);
        if (accountId.isEmpty) return;
        unawaited(
          _offer(session, () => _offers.startSession(accountId: accountId)),
        );
      },
    );
    _momentSub = _offers.moments.listen((trigger) {
      final session = _session;
      final accountId = session.accountId;
      if (accountId.isEmpty) return;
      unawaited(
        _offer(
          session,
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

  bool _isCurrent(_Session session) => mounted && identical(session, _session);

  Future<void> _offer(_Session session, Future<bool> Function() claim) async {
    if (session.busy) return;
    session.busy = true;
    try {
      await _untilNoPopup();
      if (!_isCurrent(session) || !await claim() || !_isCurrent(session)) {
        return;
      }
      final context = widget.navigatorKey.currentState?.overlay?.context;
      if (context == null || !context.mounted) return;
      await showNotificationExplainSheet(context, GetIt.I<FcmCubit>());
    } finally {
      session.busy = false;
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
