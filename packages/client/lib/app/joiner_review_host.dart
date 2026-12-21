import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/invitation/ui/message/accept_invite_messages.dart';
import 'package:tentura/features/phantoms/data/repository/joiner_review_dismissals.dart';
import 'package:tentura/features/phantoms/domain/entity/joiner_review.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/screen/joiner_review_screen.dart';
import 'package:tentura/features/phantoms/ui/widget/joiner_review_entry_scope.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import 'router/root_router.dart';

typedef _ReviewSnapshot = ({JoinerReview review, String? acceptedOwnerId});

/// Presents a joiner review the account has not acknowledged.
class JoinerReviewHost extends StatefulWidget {
  const JoinerReviewHost({
    required this.router,
    required this.child,
    super.key,
  });

  final RootRouter router;
  final Widget child;

  @override
  State<JoinerReviewHost> createState() => _JoinerReviewHostState();
}

class _JoinerReviewHostState extends State<JoinerReviewHost> {
  final _logger = Logger('JoinerReview');
  final _repository = GetIt.I.maybeGet<PhantomRepositoryPort>();
  final _dismissals = GetIt.I.maybeGet<JoinerReviewDismissals>();
  StreamSubscription<RealtimeCatchUp>? _catchUps;
  StreamSubscription<RealtimeEntityChange>? _phantomChanges;
  StreamSubscription<UiEffect>? _inviteEffects;
  MaterialPageRoute<void>? _visibleReview;
  ValueNotifier<_ReviewSnapshot>? _displayed;
  String? _pendingAcceptedOwnerId;
  Future<void>? _acknowledging;
  bool _checking = false;
  bool _refreshRequested = false;
  bool _openPendingRequested = false;
  bool _hasPending = false;
  int _accountGeneration = 0;

  @override
  void initState() {
    super.initState();
    if (_repository != null) {
      final authCubit = context.read<AuthCubit>();
      final realtime = GetIt.I.maybeGet<RealtimeSyncCase>();
      _catchUps = realtime?.catchUps.listen((_) => _scheduleReview());
      _phantomChanges = realtime
          ?.changesFor(const {RealtimeEntityKind.phantom})
          .listen((change) {
            if (change.aggregateId == authCubit.state.currentAccountId) {
              _scheduleReview();
            }
          });
      _inviteEffects = GetIt.I.maybeGet<UiEffectPort>()?.effects.listen((
        effect,
      ) {
        if (effect case ShowMessage(
          message: InviteMapConfirmationMessage(:final inviterId),
        ) when authCubit.state.isAuthenticated) {
          _pendingAcceptedOwnerId = inviterId;
          _scheduleReview();
        }
      });
      _scheduleReview();
    }
  }

  @override
  void dispose() {
    unawaited(_inviteEffects?.cancel());
    unawaited(_catchUps?.cancel());
    unawaited(_phantomChanges?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => BlocListener<AuthCubit, AuthState>(
    listenWhen: (previous, current) =>
        previous.currentAccountId != current.currentAccountId ||
        previous.isBootstrapping != current.isBootstrapping,
    listener: (_, _) {
      _accountGeneration++;
      _pendingAcceptedOwnerId = null;
      _openPendingRequested = false;
      _setHasPending(false);
      final route = _visibleReview;
      if (route != null && route.isActive) {
        route.navigator?.removeRoute(route);
      }
      _scheduleReview();
    },
    child: JoinerReviewEntryScope(
      openReview: _hasPending ? _openPendingReview : null,
      child: widget.child,
    ),
  );

  void _setHasPending(bool value) {
    if (_hasPending != value) setState(() => _hasPending = value);
  }

  void _openPendingReview() {
    _openPendingRequested = true;
    _scheduleReview();
  }

  void _scheduleReview() {
    if (_repository == null) return;
    if (_checking) {
      _refreshRequested = true;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_showReview());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  // Acceptance and the merge arrive separately. Only a matching owner in the
  // server's review can turn the pending acknowledgement into inline copy.
  String? _takeAcceptedOwner(JoinerReview review) {
    final id = _pendingAcceptedOwnerId;
    if (id == null || !review.owners.any((owner) => owner.id == id)) {
      return null;
    }
    _pendingAcceptedOwnerId = null;
    return id;
  }

  Future<void> _showReview() async {
    final repository = _repository;
    final authCubit = context.read<AuthCubit>();
    final auth = authCubit.state;
    final accountId = auth.currentAccountId;
    if (repository == null ||
        !auth.isAuthenticated ||
        auth.isBootstrapping ||
        _checking) {
      return;
    }

    final openPending = _openPendingRequested;
    _openPendingRequested = false;
    _checking = true;
    final generation = _accountGeneration;
    bool isCurrent() =>
        mounted &&
        generation == _accountGeneration &&
        authCubit.state.currentAccountId == accountId;
    try {
      final acknowledging = _acknowledging;
      if (acknowledging != null) {
        await acknowledging;
        if (!isCurrent()) return;
      }
      final displayed = _displayed;
      final review = await repository.fetchJoinerReview();
      if (!isCurrent()) return;
      if (displayed != _displayed) {
        // The user closed the review during the read. Check again after its
        // acknowledgement instead of reopening it from an older snapshot.
        _refreshRequested = true;
        return;
      }
      // Acknowledgement controls automatic presentation, not Profile access.
      _setHasPending(!review.isEmpty);
      if (displayed != null) {
        displayed.value = (
          review: review,
          acceptedOwnerId:
              _takeAcceptedOwner(review) ?? displayed.value.acceptedOwnerId,
        );
        return;
      }
      if (review.isEmpty) return;
      if (!openPending) {
        // Older clients recorded a closed review on the device only. Move that
        // record to the account once, when it covers every pending proposal,
        // and never read it again.
        final shown = await _dismissals?.read(accountId);
        if (!isCurrent()) return;
        var acknowledged = review.acknowledged;
        if (shown != null) {
          if (!acknowledged &&
              review.pendingProposals.every(
                (proposal) => shown.contains(proposal.id),
              )) {
            await repository.acknowledgeJoinerReview(review);
            acknowledged = true;
          }
          await _dismissals?.clear(accountId);
        }
        if (acknowledged || !isCurrent()) return;
      }

      var navigator = widget.router.navigatorKey.currentState;
      if (navigator == null) {
        // The initial deep link can resolve after the app builder's frame.
        await WidgetsBinding.instance.endOfFrame;
        if (!isCurrent()) return;
        navigator = widget.router.navigatorKey.currentState;
      }
      if (navigator == null || !navigator.mounted) return;
      final snapshot = ValueNotifier<_ReviewSnapshot>((
        review: review,
        acceptedOwnerId: _takeAcceptedOwner(review),
      ));
      final route = MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => ValueListenableBuilder(
          valueListenable: snapshot,
          builder: (_, current, _) => JoinerReviewScreen(
            review: current.review,
            acceptedOwnerId: current.acceptedOwnerId,
            repository: repository,
            onPendingChanged: (hasPending) {
              if (isCurrent()) _setHasPending(hasPending);
            },
          ),
        ),
      );
      // A review opened by a catch-up also fulfils a tap queued during its read.
      _openPendingRequested = false;
      _visibleReview = route;
      _displayed = snapshot;
      // Keep the read loop available for realtime hints while the route is up.
      unawaited(
        navigator.push(route).then((_) {
          _visibleReview = null;
          _displayed = null;
          final shown = snapshot.value.review;
          if (isCurrent() && !shown.acknowledged) {
            _acknowledging = _acknowledge(repository, shown);
          }
        }),
      );
      unawaited(route.completed.whenComplete(snapshot.dispose));
    } on Exception catch (error, trace) {
      _logger.warning('Could not check joiner review', error, trace);
    } finally {
      _checking = false;
      if (mounted && _refreshRequested) {
        _refreshRequested = false;
        _scheduleReview();
      }
    }
  }

  Future<void> _acknowledge(
    PhantomRepositoryPort repository,
    JoinerReview review,
  ) async {
    try {
      await repository.acknowledgeJoinerReview(review);
    } on Exception catch (error, trace) {
      _logger.warning('Could not acknowledge joiner review', error, trace);
    } finally {
      _acknowledging = null;
    }
  }
}
