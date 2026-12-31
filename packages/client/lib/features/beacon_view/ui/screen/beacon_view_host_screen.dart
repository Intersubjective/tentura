import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/app/router/beacon_view_route_normalizer.dart';
import 'package:tentura/app/router/browse_deep_link.dart';
import 'package:tentura/beacon_detail_path.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/post_view/data/repository/beacon_kind_repository.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_scope.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/beacon/beacon_room_composer_leave.dart';
import 'package:tentura/ui/navigation/is_deep_link_query.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../widget/beacon_view_loading_shell.dart';
import 'beacon_view_screen.dart';
import 'beacon_view_scope.dart';

/// Resolves the thread segment for a message-only deep link.
Future<String> resolveCanonicalThreadIdForMessage({
  required BeaconThreadsCase threadsCase,
  required String beaconId,
  required String messageId,
}) async {
  final target = await threadsCase.fetchMessageTarget(
    beaconId: beaconId,
    messageId: messageId,
  );
  return target?.threadItemId ?? RequestThread.generalId;
}

@RoutePage(name: 'BeaconViewRoute')
class BeaconViewHostScreen extends StatelessWidget implements AutoRouteWrapper {
  const BeaconViewHostScreen({
    @PathParam('id') required this.id,
    @QueryParam(kQueryIsDeepLink) this.deepLinkQuery,
    @QueryParam(kQueryBeaconViewTab) this.viewTab,
    @QueryParam(kQueryBeaconPeopleTabAttention) this.peopleTabAttention,
    @QueryParam(kQueryBeaconEntry) this.entry,
    @QueryParam(kQueryThreadId) this.threadId,
    @QueryParam(kQueryMessageId) this.messageId,
    super.key,
  });

  final String id;
  final String? deepLinkQuery;

  bool get isDeepLink => isDeepLinkQueryTruthy(deepLinkQuery);
  final String? viewTab;
  final String? peopleTabAttention;
  final String? entry;
  final String? threadId;
  final String? messageId;

  @override
  Widget build(BuildContext context) => const AutoRouter();

  @override
  Widget wrappedRoute(BuildContext context) => localScreenCubitScope(
    child: _BeaconKindGate(
      beaconId: id,
      fallbackKind: BeaconKind.request,
      entry: entry,
      builder: (kind) => _BeaconDetailPathCanonicalizer(
        beaconId: id,
        kind: kind,
        isDeepLink: isDeepLink,
        child: BlocBuilder<ProfileCubit, ProfileState>(
          buildWhen: (previous, current) =>
              previous.profile.id != current.profile.id,
          builder: (context, profileState) {
            final myProfile = profileState.profile;
            if (kind == BeaconKind.post) return _postScope(myProfile);
            return _requestScope(myProfile);
          },
        ),
      ),
      isDeepLink: isDeepLink,
    ),
  );

  Widget _postScope(Profile myProfile, {String? focusFactId}) => HomeRailFrame(
    selectedTab: HomeTab.conversations,
    child: PostViewScope(
      id: id,
      myProfile: myProfile,
      retargetOwnerHomeTabOnLeave: isDeepLink,
      focusFactId: focusFactId,
      messageId: messageId,
      // Each navigation supplies a new host, even for the same message URL.
      // Rebuilding this host (e.g. on profile changes) is not another open.
      messageLinkToken: messageId == null ? null : this,
    ),
  );

  Widget _requestScope(Profile myProfile) => BeaconViewScope(
    id: id,
    myProfile: myProfile,
    child: _BeaconViewMessageCanonicalizer(
      beaconId: id,
      threadId: threadId,
      messageId: messageId,
      deepLinkQuery: deepLinkQuery,
      entry: entry,
      child: this,
    ),
  );
}

/// Post detail URL alias — opens the Post screen directly (`#1082`).
///
/// Path and query params must be declared here (not only on the superclass)
/// so AutoRoute wires `/post/view/:id` into [PostViewRoute] args.
@RoutePage(name: 'PostViewRoute')
class PostViewHostScreen extends BeaconViewHostScreen {
  const PostViewHostScreen({
    @PathParam('id') required super.id,
    @QueryParam(kQueryIsDeepLink) super.deepLinkQuery,
    @QueryParam(kQueryBeaconViewTab) super.viewTab,
    @QueryParam(kQueryBeaconPeopleTabAttention) super.peopleTabAttention,
    @QueryParam(kQueryBeaconEntry) super.entry,
    @QueryParam(kQueryThreadId) super.threadId,
    @QueryParam(kQueryMessageId) super.messageId,
    @QueryParam(kQueryFocusFact) this.focusFact,
    super.key,
  });

  /// Fact whose actions open on arrival (`focus_fact=`).
  final String? focusFact;

  @override
  Widget wrappedRoute(BuildContext context) => localScreenCubitScope(
    child: _BeaconKindGate(
      beaconId: id,
      fallbackKind: BeaconKind.post,
      entry: entry,
      isDeepLink: isDeepLink,
      builder: (kind) {
        if (kind == BeaconKind.request) {
          return _BeaconDetailPathCanonicalizer(
            beaconId: id,
            kind: kind,
            isDeepLink: isDeepLink,
            child: BeaconViewLoadingShellFrame(
              entry: entry,
              onBack: () => unawaited(
                leaveRequestDetailScreen(
                  context,
                  beaconId: id,
                  retargetOwnerHomeTab: isDeepLink,
                ),
              ),
            ),
          );
        }
        return _BeaconDetailPathCanonicalizer(
          beaconId: id,
          kind: kind,
          isDeepLink: isDeepLink,
          child: BlocBuilder<ProfileCubit, ProfileState>(
            buildWhen: (previous, current) =>
                previous.profile.id != current.profile.id,
            builder: (context, profileState) => _postScope(
              profileState.profile,
              focusFactId: focusFact,
            ),
          ),
        );
      },
    ),
  );
}

/// Rewrites `/beacon/view/<postId>` ↔ `/post/view/<id>` in place (#1082).
class _BeaconDetailPathCanonicalizer extends StatefulWidget {
  const _BeaconDetailPathCanonicalizer({
    required this.beaconId,
    required this.kind,
    required this.isDeepLink,
    required this.child,
  });

  final String beaconId;
  final BeaconKind kind;
  final bool isDeepLink;
  final Widget child;

  @override
  State<_BeaconDetailPathCanonicalizer> createState() =>
      _BeaconDetailPathCanonicalizerState();
}

class _BeaconDetailPathCanonicalizerState
    extends State<_BeaconDetailPathCanonicalizer> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_canonicalize()),
    );
  }

  @override
  void didUpdateWidget(_BeaconDetailPathCanonicalizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind ||
        oldWidget.beaconId != widget.beaconId) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_canonicalize()),
      );
    }
  }

  Future<void> _canonicalize() async {
    if (!mounted) return;
    late final StackRouter root;
    late final String path;
    late final Map<String, String> queryParameters;
    try {
      root = context.router.root;
      final urlState = root.navigationHistory.urlState;
      path = urlState.path;
      queryParameters = urlState.uri.queryParameters;
    } on Object {
      return;
    }
    final isPost = widget.kind == BeaconKind.post;
    final wrongPrefix = isPost
        ? beaconDetailPathIsRequest(path)
        : beaconDetailPathIsPost(path);
    if (!wrongPrefix) return;

    final target = beaconDetailPathFor(
      widget.beaconId,
      isPost: isPost,
      queryParameters: queryParameters,
    );
    final coldDeepLink = widget.isDeepLink;
    final coldStack = coldDeepLink
        ? buildBrowseDeepLinkStack(Uri.parse(target))
        : null;
    if (Router.maybeOf(context) == null) {
      if (coldStack != null) {
        await root.replaceAll([
          coldStack.home,
          markBrowseStackDetailColdStart(coldStack.detail),
        ]);
      } else {
        await root.replacePath(target);
      }
      return;
    }
    try {
      root.markUrlStateForReplace();
      late Future<void> done;
      Router.neglect(context, () {
        done = coldStack != null
            ? root.replaceAll([
                coldStack.home,
                markBrowseStackDetailColdStart(coldStack.detail),
              ])
            : root.replacePath(target);
      });
      await done;
    } on Object {
      return;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Resolves the beacon kind once, then builds the matching scope.
class _BeaconKindGate extends StatefulWidget {
  const _BeaconKindGate({
    required this.beaconId,
    required this.fallbackKind,
    required this.entry,
    required this.isDeepLink,
    required this.builder,
  });

  final String beaconId;
  final BeaconKind fallbackKind;
  final String? entry;
  final bool isDeepLink;
  final Widget Function(BeaconKind kind) builder;

  @override
  State<_BeaconKindGate> createState() => _BeaconKindGateState();
}

class _BeaconKindGateState extends State<_BeaconKindGate> {
  late Future<BeaconKind> _kind = _resolve();

  Future<BeaconKind> _resolve() async {
    try {
      return await GetIt.I<BeaconKindRepository>().fetchKind(widget.beaconId);
    } on Object {
      // A failed lookup isn't evidence of a different kind. Let the screen
      // named by the route own the unavailable or retry UI.
      return widget.fallbackKind;
    }
  }

  @override
  void didUpdateWidget(_BeaconKindGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.beaconId != widget.beaconId) _kind = _resolve();
  }

  void _leaveKindGate(BuildContext context) {
    final retarget = widget.isDeepLink;
    unawaited(
      leaveRequestDetailScreen(
        context,
        beaconId: widget.beaconId,
        retargetOwnerHomeTab: retarget,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<BeaconKind>(
    future: _kind,
    builder: (context, snapshot) => snapshot.hasData
        ? widget.builder(snapshot.requireData)
        : BeaconViewLoadingShellFrame(
            entry: widget.entry,
            onBack: () => _leaveKindGate(context),
          ),
  );
}

/// Resolves `?message=` without `?thread=` into the nested detail path once.
class _BeaconViewMessageCanonicalizer extends StatefulWidget {
  const _BeaconViewMessageCanonicalizer({
    required this.beaconId,
    required this.threadId,
    required this.messageId,
    required this.deepLinkQuery,
    required this.entry,
    required this.child,
  });

  final String beaconId;
  final String? threadId;
  final String? messageId;
  final String? deepLinkQuery;
  final String? entry;
  final Widget child;

  @override
  State<_BeaconViewMessageCanonicalizer> createState() =>
      _BeaconViewMessageCanonicalizerState();
}

class _BeaconViewMessageCanonicalizerState
    extends State<_BeaconViewMessageCanonicalizer> {
  /// Set only after a successful in-place ROOM hand-off (plan §4.6).
  String? _resolvedForMessageId;

  int _intentGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_canonicalize()),
    );
  }

  @override
  void didUpdateWidget(_BeaconViewMessageCanonicalizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.messageId != widget.messageId ||
        oldWidget.threadId != widget.threadId) {
      if (oldWidget.messageId != widget.messageId) {
        _resolvedForMessageId = null;
      }
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_canonicalize()),
      );
    }
  }

  Future<void> _canonicalize() async {
    if (!mounted) return;
    final explicitThread = widget.threadId?.trim();
    if (explicitThread != null && explicitThread.isNotEmpty) return;

    final messageId = widget.messageId?.trim();
    if (messageId == null || messageId.isEmpty) return;
    if (_resolvedForMessageId == messageId) return;

    final generation = ++_intentGeneration;

    String resolvedThreadId;
    try {
      resolvedThreadId = await resolveCanonicalThreadIdForMessage(
        threadsCase: GetIt.I<BeaconThreadsCase>(),
        beaconId: widget.beaconId,
        messageId: messageId,
      );
    } on Object {
      return;
    }
    if (!mounted || generation != _intentGeneration) return;

    final normalized = normalizeBeaconViewRouteQuery(
      pathThreadId: resolvedThreadId,
      incomingQuery: {
        if (widget.deepLinkQuery != null)
          kQueryIsDeepLink: widget.deepLinkQuery!,
        if (widget.entry != null) kQueryBeaconEntry: widget.entry!,
        kQueryMessageId: messageId,
      },
    );

    await context.router.replace(
      beaconViewOperationalFromNormalized(normalized),
    );
    if (!mounted || generation != _intentGeneration) return;

    _resolvedForMessageId = messageId;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

@RoutePage()
class BeaconViewOperationalScreen extends StatelessWidget {
  const BeaconViewOperationalScreen({
    @PathParam.inherit('id') this.id = '',
    @QueryParam(kQueryIsDeepLink) this.deepLinkQuery,
    @QueryParam(kQueryBeaconViewTab) this.viewTab,
    @QueryParam(kQueryBeaconPeopleTabAttention) this.peopleTabAttention,
    @QueryParam(kQueryBeaconEntry) this.entry,
    @QueryParam(kQueryThreadId) this.threadId,
    @QueryParam(kQueryMessageId) this.messageId,
    @QueryParam(kQueryPlanStepId) this.stepId,
    @QueryParam(kQueryPlanPage) this.planPage,
    @QueryParam(kQueryPlanRevision) this.planRevision,
    @QueryParam(kQueryFocusFact) this.focusFact,
    super.key,
  });

  final String id;
  final String? deepLinkQuery;

  bool get isDeepLink => isDeepLinkQueryTruthy(deepLinkQuery);
  final String? viewTab;
  final String? peopleTabAttention;
  final String? entry;
  final String? threadId;
  final String? messageId;

  /// Plan step whose card opens once the plan loads (`tab=plan`).
  final String? stepId;

  /// Page open over the plan (`tab=plan&page=history|edit`).
  final String? planPage;

  /// With `page=history`: the revision to open.
  final String? planRevision;

  /// Fact whose actions open on arrival (`focus_fact=`).
  final String? focusFact;

  @override
  Widget build(BuildContext context) {
    return BeaconViewScreen(
      focusFactId: focusFact,
      id: id,
      isDeepLink: isDeepLink,
      viewTab: viewTab,
      peopleTabAttention: peopleTabAttention,
      entry: entry,
      threadId: threadId,
      messageId: messageId,
      stepId: stepId,
      planPage: planPage,
      planRevision: planRevision,
    );
  }
}
