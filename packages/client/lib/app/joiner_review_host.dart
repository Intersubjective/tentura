import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/phantoms/data/repository/joiner_review_dismissals.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/screen/joiner_review_screen.dart';

import 'router/root_router.dart';

/// Presents the first nonempty review above the account's current destination.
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
  final _dismissedAccounts = <String>{};
  final _repository = GetIt.I.maybeGet<PhantomRepositoryPort>();
  final _dismissals = GetIt.I.maybeGet<JoinerReviewDismissals>();
  StreamSubscription<RealtimeCatchUp>? _catchUps;
  MaterialPageRoute<void>? _visibleReview;
  bool _checking = false;
  int _accountGeneration = 0;

  @override
  void initState() {
    super.initState();
    if (_repository != null) {
      // Signup and invitation acceptance can finish before the merge job.
      // Check again on the existing resume/reconnect catch-up path.
      _catchUps = GetIt.I.maybeGet<RealtimeSyncCase>()?.catchUps.listen(
        (_) => _scheduleReview(),
      );
      _scheduleReview();
    }
  }

  @override
  void dispose() {
    unawaited(_catchUps?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => BlocListener<AuthCubit, AuthState>(
    listenWhen: (previous, current) =>
        previous.currentAccountId != current.currentAccountId ||
        previous.isBootstrapping != current.isBootstrapping,
    listener: (_, _) {
      _accountGeneration++;
      final route = _visibleReview;
      if (route != null && route.isActive) {
        route.navigator?.removeRoute(route);
      }
      _scheduleReview();
    },
    child: widget.child,
  );

  void _scheduleReview() {
    if (_repository == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_showReview());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _showReview() async {
    final repository = _repository;
    final authCubit = context.read<AuthCubit>();
    final auth = authCubit.state;
    final accountId = auth.currentAccountId;
    if (repository == null ||
        !auth.isAuthenticated ||
        auth.isBootstrapping ||
        _checking ||
        _dismissedAccounts.contains(accountId)) {
      return;
    }

    _checking = true;
    final generation = _accountGeneration;
    bool isCurrent() =>
        mounted &&
        generation == _accountGeneration &&
        authCubit.state.currentAccountId == accountId;
    try {
      if (await _dismissals?.wasDismissed(accountId) ?? false) {
        _dismissedAccounts.add(accountId);
        return;
      }
      if (!isCurrent()) return;
      final review = await repository.fetchJoinerReview();
      if (!isCurrent() || review.isEmpty) return;

      var navigator = widget.router.navigatorKey.currentState;
      if (navigator == null) {
        // The initial deep link can resolve after the app builder's frame.
        await WidgetsBinding.instance.endOfFrame;
        if (!isCurrent()) return;
        navigator = widget.router.navigatorKey.currentState;
      }
      if (navigator == null || !navigator.mounted) return;
      final route = MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) =>
            JoinerReviewScreen(review: review, repository: repository),
      );
      _visibleReview = route;
      await navigator.push(route);
      _visibleReview = null;
      if (isCurrent()) {
        _dismissedAccounts.add(accountId);
        await _dismissals?.dismiss(accountId);
      }
    } on Exception catch (error, trace) {
      _logger.warning('Could not check joiner review', error, trace);
    } finally {
      _checking = false;
      if (mounted && generation != _accountGeneration) _scheduleReview();
    }
  }
}
