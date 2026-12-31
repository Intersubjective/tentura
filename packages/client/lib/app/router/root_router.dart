import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart'
    show
        BuildContext,
        Builder,
        DialogRoute,
        Route,
        RouteInformation,
        RouteInformationReportingType,
        Widget;
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/port/unsaved_changes_guard_port.dart';
import 'package:tentura/domain/attention/destination_map.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/app/platform/landing_redirect.dart';

import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/util/field_arranging_browser_back.dart';
import 'package:tentura/features/invitation/domain/invite_code.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import 'accept_invite_guard.dart';
import 'beacon_view_route_normalizer.dart';
import 'browse_deep_link.dart';
import 'entity_path_param_guard.dart';
import 'credential_link_deep_link.dart';
import 'home_tab_branches.dart';
import 'invite_deep_link.dart';
import 'overlay_back_observer.dart';
import 'recover_route_guard.dart';
import 'root_router.gr.dart';
import 'unknown_hash_route_notice.dart';

export 'package:auto_route/auto_route.dart';

export 'home_tab_branches.dart';
export 'root_router.gr.dart';

// Browser hash routing encodes the destination in the fragment of the root URL.
// A fragment on a non-root path is an anchor, not a second destination.
bool _hasHashPath(Uri uri) =>
    (uri.path.isEmpty || uri.path == '/') &&
    uri.fragment.startsWith('/') &&
    !uri.fragment.startsWith('//');

Uri normalizeBeaconViewThreadDeepLink(Uri uri) {
  for (final prefix in [kPathBeaconView, kPathPostView]) {
    final match = RegExp(
      '^${RegExp.escape(prefix)}/([^/]+)/thread/([^/]+)\$',
    ).firstMatch(uri.path);
    if (match == null) continue;
    final normalized = normalizeBeaconViewRouteQuery(
      pathThreadId: match.group(2),
      incomingQuery: uri.queryParameters,
    );
    return uri.replace(
      path: '$prefix/${match.group(1)}',
      queryParameters: normalized.queryParameters,
    );
  }
  return uri;
}

@singleton
@AutoRouterConfig()
class RootRouter extends RootStackRouter implements AppNavigator {
  RootRouter(
    this._logger,
    this._authCubit,
    this._settingsCubit,
    this._postJoinNavigationCubit,
  ) {
    if (!kIsWeb) navigationHistory.addListener(_rememberHomeTab);
  }

  // Keep the last visible non-Profile tab of this Home shell. AutoRoute's
  // previousIndex can also be the synthetic default tab on a cold deep link.
  ({Key homeId, int index})? _previousHomeTab;

  void _rememberHomeTab() {
    // The initial URL can be published before the tabs controller mounts.
    if (navigationHistory.urlState.segments case [
      final home,
      final branch,
      ...,
    ] when home.name == HomeRoute.name) {
      for (final spec in HomeTabSpec.all) {
        if (spec.tab != HomeTab.me && spec.shell.name == branch.name) {
          _previousHomeTab = (homeId: home.id, index: spec.index);
          return;
        }
      }
    }
  }

  @override
  Future<bool> maybePopTop<T extends Object?>([T? result]) async {
    if (await super.maybePopTop(result)) return true;
    // Native Back at the Profile root should select a tab, not replay a URL
    // for a child page that the navigator has already popped.
    final previous = _previousHomeTab;
    final url = navigationHistory.urlState;
    if (!kIsWeb &&
        previous != null &&
        url.path == kPathProfile &&
        url.segments.firstOrNull?.id == previous.homeId) {
      final tabs = innerRouterOf<TabsRouter>(HomeRoute.name);
      if (tabs != null) {
        tabs.setActiveIndex(previous.index);
        return true;
      }
    }
    return false;
  }

  late final reevaluateListenable = _ReevaluateFromStreams([
    _settingsCubit.stream.map((e) => e.introEnabled),
    _authCubit.stream.map((e) => (e.deferAuthRedirects, e.currentAccountId)),
  ]);

  final Logger _logger;

  late final _overlayBack = OverlayBackObserver(this);

  final AuthCubit _authCubit;

  final SettingsCubit _settingsCubit;

  final PostJoinNavigationCubit _postJoinNavigationCubit;

  PageRouteInfo? _redirectIfUnauthenticated() {
    if (_authCubit.state.deferAuthRedirects) {
      return null;
    }
    return _authCubit.state.isNotAuthenticated ? const AuthLoginRoute() : null;
  }

  /// Web onboarding lives on the static landing (post-signup pager); the WASM
  /// app never shows IntroScreen. Native keeps the Drift-backed intro flag.
  bool get _introPending => !kIsWeb && _settingsCubit.state.introEnabled;

  /// Backs the [ProfileViewRoute] "viewing my own profile" guard and re-reads
  /// the current auth state for every navigation.
  bool _checkIfIsMe(String id) => _authCubit.state.checkIfIsMe(id);

  @override
  @disposeMethod
  void dispose() {
    _overlayBack.dispose();
    if (!kIsWeb) navigationHistory.removeListener(_rememberHomeTab);
    reevaluateListenable.dispose();
    super.dispose();
  }

  /// `config()` asks for the provider before the `Router` listens to it, which
  /// puts the overlay observer ahead of it.
  @override
  AutoRouteInformationProvider routeInfoProvider({
    RouteInformation? initialRouteInformation,
    bool Function(String? location)? neglectWhen,
  }) {
    _overlayBack.attach();
    return super.routeInfoProvider(
      initialRouteInformation: initialRouteInformation,
      neglectWhen: neglectWhen,
    );
  }

  @override
  RouteType get defaultRouteType => const RouteType.adaptive();

  /// The page draws the dialog itself, down to the edges of a phone.
  static Route<T> _dialogRoute<T>(
    BuildContext context,
    Widget child,
    AutoRoutePage<T> page,
  ) => DialogRoute<T>(
    context: context,
    settings: page,
    useSafeArea: false,
    builder: (_) => child,
  );

  /// Routing-only tests replace the entire branch, including its session,
  /// when they substitute a label page for the Field screen.
  @visibleForTesting
  PageInfo? fieldShellOverride;

  @override
  List<AutoRoute> get routes => [
    // Home
    AutoRoute(
      initial: true,
      page: HomeRoute.page,
      path: kPathHome,
      children: [
        // Conversations (Posts: list beside the open chat)
        AutoRoute(
          initial: HomeTabSpec.defaultTab == HomeTab.conversations,
          page: conversationsTabShell.page,
          path: kPathConversations.split('/').last,
          children: [
            AutoRoute(initial: true, page: ConversationsRoute.page, path: ''),
          ],
        ),
        // My Work
        AutoRoute(
          initial: HomeTabSpec.defaultTab == HomeTab.work,
          page: workTabShell.page,
          path: kPathMyWork.split('/').last,
          children: [
            AutoRoute(initial: true, page: MyWorkRoute.page, path: ''),
          ],
        ),
        // Field Overview and its dashboard sections.
        AutoRoute(
          initial: HomeTabSpec.defaultTab == HomeTab.constellation,
          page:
              fieldShellOverride ??
              PageInfo(
                constellationTabShell.name,
                builder: (_) => Builder(
                  // Tabs create page descriptors eagerly, even for an unopened Field.
                  builder: (_) =>
                      ConstellationScreen.session(const AutoRouter()),
                ),
              ),
          path: kPathConstellation.split('/').last,
          children: [
            AutoRoute(initial: true, page: ConstellationRoute.page, path: ''),
            AutoRoute(
              page: FieldDashboardRoute.page,
              path: 'overview/:section',
            ),
          ],
        ),
        // Inbox (tab body only; rejected archive is a root-level full-screen route)
        AutoRoute(
          initial: HomeTabSpec.defaultTab == HomeTab.inbox,
          page: inboxTabShell.page,
          path: kPathInbox.split('/').last,
          children: [
            AutoRoute(initial: true, page: InboxRoute.page, path: ''),
          ],
        ),
        // Me (Profile)
        AutoRoute(
          initial: HomeTabSpec.defaultTab == HomeTab.me,
          page: meTabShell.page,
          path: kPathProfile.split('/').last,
          children: [
            AutoRoute(initial: true, page: ProfileRoute.page, path: ''),
            AutoRoute(page: FriendsRoute.page, path: 'people'),
            AutoRoute(page: BlockedUsersRoute.page, path: 'people/blocked'),
          ],
        ),
      ],
      guards: [
        AutoRouteGuard.redirect(
          (_) => _introPending ? const IntroRoute() : null,
        ),
        AutoRouteGuard.redirect((_) => _redirectIfUnauthenticated()),
      ],
    ),

    // Inbox rejected archive belongs to the root browse-detail stack.
    AutoRoute(
      page: InboxRejectedRoute.page,
      path: kPathInboxRejected,
    ),
    RedirectRoute(path: kPathInboxTriage, redirectTo: kPathInbox),
    AutoRoute(
      page: InboxWatchingRoute.page,
      path: kPathInboxWatching,
    ),
    AutoRoute(
      page: UpdatesRoute.page,
      path: kPathInboxHistory,
    ),

    RedirectRoute(
      path: kPathUpdates,
      redirectTo: kPathInboxHistory,
    ),

    RedirectRoute(path: kPathNotifications, redirectTo: kPathUpdates),

    RedirectRoute(path: kPathHomePostsAlias, redirectTo: kPathConversations),
    RedirectRoute(path: kPathHomeActivityAlias, redirectTo: kPathInbox),
    RedirectRoute(path: kPathHomePeopleAlias, redirectTo: kPathPeople),
    RedirectRoute(path: kPathNetwork, redirectTo: kPathPeople),
    RedirectRoute(path: '$kPathNetwork/blocked', redirectTo: kPathBlockedUsers),
    RedirectRoute(path: kPathProfileTabAlias, redirectTo: kPathProfile),
    RedirectRoute(path: kPathRoutingMute, redirectTo: kPathStatements),

    // Notification settings (full-screen stack route; no bottom tabs)
    AutoRoute(
      page: NotificationSettingsRoute.page,
      path: kPathNotificationSettings,
      guards: [
        AutoRouteGuard.redirect(
          (_) => _introPending ? const IntroRoute() : null,
        ),
        AutoRouteGuard.redirect((_) => _redirectIfUnauthenticated()),
      ],
    ),

    AutoRoute(
      page: StatementsRoute.page,
      path: kPathStatements,
      guards: [
        AutoRouteGuard.redirect(
          (_) => _introPending ? const IntroRoute() : null,
        ),
        AutoRouteGuard.redirect((_) => _redirectIfUnauthenticated()),
      ],
    ),

    AutoRoute(
      page: PeopleTagsRoute.page,
      path: kPathPeopleTags,
      guards: [
        AutoRouteGuard.redirect(
          (_) => _introPending ? const IntroRoute() : null,
        ),
        AutoRouteGuard.redirect((_) => _redirectIfUnauthenticated()),
      ],
    ),

    AutoRoute(
      page: MyFactsRoute.page,
      path: kPathMyFacts,
      guards: [
        AutoRouteGuard.redirect(
          (_) => _introPending ? const IntroRoute() : null,
        ),
        AutoRouteGuard.redirect((_) => _redirectIfUnauthenticated()),
      ],
    ),

    AutoRoute(
      page: PeopleAutoTagRoute.page,
      path: kPathPeopleAutoTag,
      guards: [
        AutoRouteGuard.redirect(
          (_) => _introPending ? const IntroRoute() : null,
        ),
        AutoRouteGuard.redirect((_) => _redirectIfUnauthenticated()),
      ],
    ),

    AutoRoute(
      page: PeopleTagRoute.page,
      path: kPathPeopleTag,
      guards: [
        AutoRouteGuard.redirect(
          (_) => _introPending ? const IntroRoute() : null,
        ),
        AutoRouteGuard.redirect((_) => _redirectIfUnauthenticated()),
      ],
    ),

    AutoRoute(
      page: DebugSettingsRoute.page,
      path: kPathDebugSettings,
      guards: [
        AutoRouteGuard.redirect(
          (_) => _introPending ? const IntroRoute() : null,
        ),
        AutoRouteGuard.redirect((_) => _redirectIfUnauthenticated()),
      ],
    ),

    // Intro (native only — web onboarding is on the static landing)
    AutoRoute(
      keepHistory: false,
      maintainState: false,
      page: IntroRoute.page,
      guards: [
        AutoRouteGuard.redirect(
          (_) => _introPending ? null : const AuthLoginRoute(),
        ),
      ],
    ),

    // Login — web has no login UI: bounce unauthenticated users to the landing
    // (`goToLanding` is a no-op on native, where the login screen still shows).
    AutoRoute(
      maintainState: false,
      page: AuthLoginRoute.page,
      path: kPathSignIn,
      guards: [
        AutoRouteGuard.redirect((_) {
          if (_authCubit.state.deferAuthRedirects) {
            return null;
          }
          if (_authCubit.state.isAuthenticated) return const HomeRoute();
          goToLanding();
          return null;
        }),
      ],
    ),

    // Seed recovery — web entry without session; native uses AuthLoginScreen too.
    AutoRoute(
      maintainState: false,
      page: RecoverRoute.page,
      path: kPathRecover,
      guards: [
        AutoRouteGuard.redirect((resolver) {
          if (_authCubit.state.deferAuthRedirects) {
            return null;
          }
          if (!_authCubit.state.isAuthenticated) {
            return null;
          }
          return resolveRecoverAuthenticatedRedirect(
            inviteQuery: resolver.route.queryParams.optString('invite'),
          );
        }),
      ],
    ),

    // Profile Register — web invite deep-links belong to the landing; bounce to
    // its `/invite/:id` page. Native keeps the in-app register screen.
    AutoRoute(
      keepHistory: false,
      maintainState: false,
      fullscreenDialog: true,
      page: AuthRegisterRoute.page,
      path: '$kPathSignUp/:id',
      guards: [
        AutoRouteGuard.redirect((resolver) {
          if (_authCubit.state.isAuthenticated) {
            if (_postJoinNavigationCubit.hasPending) {
              return HomeRoute(
                children: [
                  inboxTabShell(children: [InboxRoute()]),
                ],
              );
            }
            return ProfileRoute();
          }
          final rawCode = resolver.route.params.getString('id');
          // #1124: malformed codes cannot be previewed on the landing host
          // (`parseInviteCode` drops them). Keep the user in WASM signup so the
          // invite field and the shared format messages can show.
          if (kIsWeb && diagnoseInviteCodeFormat(rawCode) != null) {
            return null;
          }
          goToLanding(invitePath: '/invite/$rawCode');
          return null;
        }),
      ],
    ),

    // Accept invite — existing authenticated user confirms, then befriends issuer.
    AutoRoute(
      keepHistory: false,
      maintainState: false,
      fullscreenDialog: true,
      page: AcceptInviteRoute.page,
      path: '$kPathAcceptInvite/:id',
      guards: [
        AutoRouteGuard.redirect((resolver) {
          final code = resolver.route.params.getString('id');
          if (_authCubit.state.isAuthenticated) {
            return null;
          }
          final requestId = resolver.route.queryParams.optString('r');
          final bounced = goToLanding(
            invitePath: inviteLandingUri(code, requestId: requestId).toString(),
          );
          return switch (resolveAcceptInviteGuard(
            isAuthenticated: false,
            code: code,
            bouncedToLanding: bounced,
          )) {
            AcceptInviteGuardAllow() => null,
            AcceptInviteGuardLeaving() => null,
            AcceptInviteGuardSignup(:final code) => AuthRegisterRoute(id: code),
          };
        }),
      ],
    ),

    // Other-user profiles live on the root browse stack. Viewing my own
    // profile remains the documented Home/Me special case.
    AutoRoute(
      usesPathAsKey: true,
      page: ProfileViewRoute.page,
      path: '$kPathProfileView/:id',
      guards: [
        AutoRouteGuard.simple((resolver, router) {
          final id = resolver.route.params.getString('id');
          if (!_checkIfIsMe(id)) {
            resolver.next();
            return;
          }
          resolver.next(false);
          unawaited(
            router.navigate(
              HomeRoute(
                children: [
                  meTabShell(children: [ProfileRoute()]),
                ],
              ),
            ),
          );
        }),
      ],
    ),

    // Profile Edit — do not set maintainState: false: gallery + image_cropper
    // push routes while this screen is covered; that disposed BlocProvider and
    // closed ProfileEditCubit before pickAndCropImage completed (emit after close).
    AutoRoute(
      keepHistory: false,
      fullscreenDialog: true,
      page: ProfileEditRoute.page,
      path: kPathProfileEdit,
    ),

    // Settings — a page (back arrow), not a modal task (close).
    // It stays mounted under a page it opened: Back returns to the same rows
    // and scroll position.
    AutoRoute(
      page: SettingsRoute.page,
      path: kPathSettings,
      guards: [
        AutoRouteGuard.redirect((_) => _redirectIfUnauthenticated()),
      ],
    ),

    AutoRoute(
      keepHistory: false,
      maintainState: false,
      page: ChatBackgroundRoute.page,
      path: kPathChatBackground,
      guards: [
        AutoRouteGuard.redirect((_) => _redirectIfUnauthenticated()),
      ],
    ),

    // Settings > Sign-in methods (list / remove account credentials)
    AutoRoute(
      keepHistory: false,
      maintainState: false,
      page: CredentialsRoute.page,
      path: kPathSignInMethods,
      guards: [
        AutoRouteGuard.redirect((_) => _redirectIfUnauthenticated()),
      ],
    ),

    // Beacon Create — do not set maintainState: false: image_cropper (and the
    // gallery picker) push routes while this screen is covered; that disposed
    // BlocProvider and closed BeaconCreateCubit before adjustCoverCrop /
    // pickImages completed (emit after close).
    AutoRoute(
      keepHistory: false,
      fullscreenDialog: true,
      page: BeaconCreateRoute.page,
      path: kPathBeaconNew,
    ),

    // Post create: same reasoning as Beacon Create — the image picker pushes
    // routes while this screen is covered.
    AutoRoute(
      keepHistory: false,
      fullscreenDialog: true,
      page: PostCreateRoute.page,
      path: kPathPostNew,
    ),

    // Request detail and its nested thread route live on the root browse
    // stack, preserving the mounted Home or Forward source below them.
    AutoRoute(
      usesPathAsKey: true,
      page: BeaconViewRoute.page,
      path: '$kPathBeaconView/:id',
      guards: [
        AutoRouteGuard.simple((resolver, router) {
          final id = resolver.route.params.getString('id');
          if (!isSubstitutedEntityIdPathParam(id)) {
            UnknownHashRouteNotice.instance.schedule();
            resolver.next(false);
            unawaited(router.replacePath(kPathHome));
            return;
          }
          resolver.next();
        }),
      ],
      children: [
        AutoRoute(
          page: BeaconViewOperationalRoute.page,
          path: '',
          initial: true,
        ),
      ],
    ),

    // Post detail (alias of BeaconViewRoute; old /beacon/view/ links unchanged).
    AutoRoute(
      usesPathAsKey: true,
      page: PostViewRoute.page,
      path: '$kPathPostView/:id',
      guards: [
        AutoRouteGuard.simple((resolver, router) {
          final id = resolver.route.params.getString('id');
          if (!isSubstitutedEntityIdPathParam(id)) {
            UnknownHashRouteNotice.instance.schedule();
            resolver.next(false);
            unawaited(router.replacePath(kPathHome));
            return;
          }
          resolver.next();
        }),
      ],
      children: [
        AutoRoute(
          page: BeaconViewOperationalRoute.page,
          path: '',
          initial: true,
        ),
      ],
    ),

    // Request lobby (U088): questions before helping.
    RedirectRoute(
      path: '$kPathBeaconQuestions/:id',
      redirectTo: '$kPathBeaconLobby/:id',
    ),
    AutoRoute(
      usesPathAsKey: true,
      page: BeaconLobbyRoute.page,
      path: '$kPathBeaconLobby/:id',
    ),

    // Forward Beacon
    AutoRoute(
      usesPathAsKey: true,
      fullscreenDialog: true,
      page: ForwardBeaconRoute.page,
      path: '$kPathForwardBeacon/:id',
    ),

    // Forward existing request to a person (profile entry point)
    // over the page it was opened from.
    CustomRoute<void>(
      usesPathAsKey: true,
      page: PersonForwardRoute.page,
      path: '$kPathForwardPerson/:id',
      customRouteBuilder: _dialogRoute,
    ),

    // All Requests authored by this person.
    AutoRoute(
      usesPathAsKey: true,
      page: BeaconRoute.page,
      path: '$kPathBeaconViewAll/:id',
    ),

    // Requests authored by :id that the viewer was ever forwarded.
    AutoRoute(
      usesPathAsKey: true,
      page: InvolvedBeaconRoute.page,
      path: '$kPathBeaconInvolvedAll/:id',
    ),

    // Rating browse detail.
    AutoRoute(
      usesPathAsKey: true,
      page: RatingRoute.page,
      path: kPathRating,
    ),

    // Genealogy browse detail.
    AutoRoute(
      usesPathAsKey: true,
      page: InviteGenealogyRoute.page,
      path: kPathInviteGenealogy,
    ),

    // Register the forwards graph before the trust graph so
    // /graph/forwards/:id cannot match /graph/:id as id "forwards".
    AutoRoute(
      usesPathAsKey: true,
      page: ForwardsGraphRoute.page,
      path: '$kPathForwardsGraph/:id',
    ),

    AutoRoute(
      usesPathAsKey: true,
      page: GraphRoute.page,
      path: '$kPathGraph/:id',
    ),

    // Complaint
    AutoRoute(
      keepHistory: false,
      usesPathAsKey: true,
      maintainState: false,
      page: ComplaintRoute.page,
      path: '$kPathComplaint/:id',
    ),

    // default
    RedirectRoute(
      path: '*',
      redirectTo: kPathHome,
    ),
  ];

  FutureOr<DeepLink> deepLinkBuilder(PlatformDeepLink deepLink) {
    // AutoRoute already popped the pageless sheet in setNewRoutePath.
    // Replaying the same Field URL would replace the underlying Home stack.
    if (!deepLink.initial && fieldModalBack && deepLink.uri == urlState.uri) {
      return DeepLink.none;
    }
    // Platform history can remove an editor without invoking PopScope.
    final pending = _saveBeforeDraftRouteLeave(deepLink.uri);
    if (pending == null) return _resolveDeepLink(deepLink);
    return pending.then((canLeave) {
      if (canLeave) return _resolveDeepLink(deepLink);
      // Back already moved the browser to the destination. Push the editor
      // URL again without touching the widget stack or replacing the Back target.
      routeInfoProvider().routerReportsNewRouteInformation(
        RouteInformation(uri: urlState.uri, state: urlState.pathState),
        type: RouteInformationReportingType.navigate,
      );
      return DeepLink.none;
    });
  }

  DeepLink _resolveDeepLink(PlatformDeepLink deepLink) {
    _logger.info('DeepLinkBuilder: ${deepLink.uri}');
    final transformed = _transformDeepLink(deepLink.uri);
    if (!deepLink.initial &&
        transformed.query.isEmpty &&
        (transformed.path == kPathConstellation ||
            transformed.path.startsWith('$kPathConstellation/overview/'))) {
      final tabs = innerRouterOf<TabsRouter>(HomeRoute.name);
      final field = tabs?.innerRouterOf<StackRouter>(
        constellationTabShell.name,
      );
      if (tabs?.activeIndex ==
              HomeTabSpec.forTab(HomeTab.constellation).index &&
          field != null) {
        final section = field.current.name == FieldDashboardRoute.name
            ? field.current.params.optString('section')
            : null;
        final toOverview = transformed.path == kPathConstellation;
        final uncoverSection =
            section != null &&
            transformed.path == '$kPathConstellation/overview/$section';
        // Browser Back already traversed history. Uncover the mounted Field
        // session, including its selected day, filter and scroll position,
        // instead of replaying the Home link and constructing another one.
        if ((toOverview &&
                (section != null || current.name != HomeRoute.name)) ||
            (uncoverSection && current.name != HomeRoute.name)) {
          markUrlStateForReplace();
          if (current.name != HomeRoute.name) {
            removeUntil((route) => route.name == HomeRoute.name);
          }
          if (toOverview && section != null) field.removeLast();
          return DeepLink.none;
        }
      }
    }
    // A profile may cover a live Forward picker. Uncover the mounted
    // draft rather than replacing it with a new deep-link destination.
    if (!deepLink.initial &&
        current.name == ProfileViewRoute.name &&
        stackData.length > 1) {
      final previous = stackData[stackData.length - 2];
      if (previous.name == ForwardBeaconRoute.name &&
          transformed.path ==
              '$kPathForwardBeacon/${previous.params.getString('id')}' &&
          transformed.queryParameters[kQueryForwardTags] ==
              previous.queryParams.optString(kQueryForwardTags)) {
        markUrlStateForReplace();
        removeLast();
        return DeepLink.none;
      }
    }
    // Profile and People are the Back sources for the nested pages, even
    // when the platform parser omits prefix matches (notably on web).
    if (_isPeoplePath(transformed.path)) {
      return DeepLink.path(transformed.toString());
    }
    final browseStack = buildBrowseDeepLinkStack(transformed);
    if (browseStack != null) {
      if (deepLink.initial) {
        return DeepLink([
          browseStack.home,
          markBrowseStackDetailColdStart(browseStack.detail),
          ?browseStack.dialog,
        ]);
      }
      // Browser back/forward within the detail on top (e.g. a Request's
      // `tab=plan&page=history` → `tab=plan`): update it in place. Pushing
      // a fresh copy adds a history entry, so back would bounce between the
      // two URLs instead of leaving. Back to a detail lower on the stack
      // (Questions → its Request, #689) returns to that page, closing what
      // is above it, rather than pushing a second copy on top.
      final dialog = browseStack.dialog;
      if (dialog != null) {
        final isOpen = _isOnStack(dialog);
        return DeepLink([
          if (!isOpen && !_isOnStack(browseStack.detail)) browseStack.detail,
          dialog,
        ], navigate: isOpen);
      }
      return DeepLink(
        [browseStack.detail],
        navigate: _isOnStack(browseStack.detail),
      );
    }
    return transformed == deepLink.uri
        ? deepLink
        : DeepLink.path(transformed.toString());
  }

  bool _isOnStack(PageRouteInfo detail) => stackData.any(
    (route) =>
        route.name == detail.routeName &&
        route.params.optString('id') == detail.rawPathParams['id'],
  );

  Future<Uri> deepLinkTransformer(Uri uri) =>
      SynchronousFuture(_transformDeepLink(uri));

  Future<bool>? _saveBeforeDraftRouteLeave(Uri destination) {
    final from = urlState.uri;
    if (kIsWeb &&
        (from.path == kPathBeaconNew || from.path == kPathPostNew) &&
        (from.path != destination.path ||
            from.queryParameters[kQueryBeaconDraftId] !=
                destination.queryParameters[kQueryBeaconDraftId]) &&
        GetIt.I.isRegistered<UnsavedChangesGuardPort>()) {
      if (GetIt.I<UnsavedChangesGuardPort>()
          case final DraftRouteLeaveGuard guard) {
        return guard.saveBeforeDraftRouteLeave();
      }
    }
    return null;
  }

  Uri _transformDeepLink(Uri link) {
    final hashPath = _hasHashPath(link)
        ? Uri.tryParse(link.fragment) ?? link
        : link;
    final uri = normalizeBeaconViewThreadDeepLink(hashPath);
    final credentialLink = transformCredentialLinkDeepLink(uri: uri);
    if (credentialLink.path == kPathSignInMethods &&
        credentialLink.queryParameters.containsKey(kQueryCredentialLinked)) {
      return credentialLink;
    }
    final invitePath = transformInviteDeepLink(
      uri: uri,
      isAuthenticated: _authCubit.state.isAuthenticated,
    );
    if (invitePath.path != uri.path) {
      return invitePath;
    }
    final legacyGraph = transformLegacyTrustGraphDeepLink(uri);
    if (legacyGraph.path != uri.path) {
      return legacyGraph;
    }
    if (_shouldScheduleUnknownHashRouteNotice(uri.path)) {
      UnknownHashRouteNotice.instance.schedule();
      if (hashPath != link) return Uri(path: HomeTabSpec.defaultSpec.path);
    }
    return uri;
  }

  static bool _isPeoplePath(String path) => switch (path) {
    kPathPeople ||
    kPathBlockedUsers ||
    kPathHomePeopleAlias ||
    kPathNetwork ||
    '$kPathNetwork/blocked' => true,
    _ => false,
  };

  static const _productVocabularyAliasPaths = {
    kPathHomePostsAlias,
    kPathHomeActivityAlias,
    kPathHomePeopleAlias,
    kPathProfileTabAlias,
  };

  /// Whether [path] has no dedicated route and will fall back via `*`.
  @visibleForTesting
  bool pathResolvesThroughWildcardFallback(String path) {
    final matches = matcher.match(path);
    if (matches == null || matches.isEmpty) {
      return true;
    }
    return matches.last.flattened.any((match) => match.redirectedFrom == '*');
  }

  bool _shouldScheduleUnknownHashRouteNotice(String path) {
    if (path.isEmpty || path == '/' || path == kPathHome) {
      return false;
    }
    if (_productVocabularyAliasPaths.contains(path)) {
      return false;
    }
    return pathResolvesThroughWildcardFallback(path);
  }

  /// Opens a notification [rawLink] above the current root source.
  ///
  /// Cold starts (no Home on the root stack) use the typed semantic Home
  /// owner from [buildBrowseDeepLinkStack]. Warm starts keep the mounted Home
  /// tab (or Forward flow) in place and push the canonical root detail above
  /// it.
  Future<void> openFromNotificationLink(
    String rawLink, {
    bool preferUpdatesBranch = false,
    HomeTab? preferHomeTab,
  }) async {
    if (rawLink.isEmpty) return;

    final rawUri = _notificationUriFromRaw(rawLink);
    final destRoom = rawUri.queryParameters['dest'] == 'room';
    var normalized = _transformDeepLink(rawUri);
    if (destRoom && normalized.path.startsWith(kPathBeaconView)) {
      final query = Map<String, String>.from(normalized.queryParameters)
        ..[kQueryBeaconEntry] = kBeaconEntryRoomNotification;
      normalized = normalized.replace(queryParameters: query);
    }

    // Navigate within Home instead of pushing a second copy.
    if (normalized.path == kPathInbox ||
        normalized.path == kPathProfile ||
        _isPeoplePath(normalized.path)) {
      popUntilRouteWithName(HomeRoute.name);
      await navigatePath(normalized.toString(), includePrefixMatches: true);
      return;
    }

    final browseStack = buildBrowseDeepLinkStack(normalized);
    // Cold means no Home on the root stack. Home's tabs router is not the
    // test: a Home covered since a cold deep link has not built its tab shell
    // yet (#927), and replacing the stack would drop the page the person is
    // on. Such a Home takes the warm path; the detail goes on top.
    final homeOnStack = stackData.any((r) => r.name == HomeRoute.name);
    final tabs = innerRouterOf<TabsRouter>(HomeRoute.name);
    if (!homeOnStack && browseStack != null) {
      final preferredHome = _coldStartHomeForTab(
        preferUpdatesBranch: preferUpdatesBranch,
        preferHomeTab: preferHomeTab,
      );
      final home = preferredHome ?? browseStack.home;
      await replaceAll([home, browseStack.detail, ?browseStack.dialog]);
      return;
    }
    final branchTab =
        preferHomeTab ?? (preferUpdatesBranch ? HomeTab.inbox : null);
    if (branchTab != null && tabs != null) {
      tabs.setActiveIndex(HomeTabSpec.forTab(branchTab).index);
      if (branchTab == HomeTab.inbox) {
        GetIt.I<HomeTabReselectCubit>().requestInboxReceipts();
      }
    }

    final query = normalized.queryParameters.isEmpty
        ? ''
        : Uri(queryParameters: normalized.queryParameters).query;
    await pushPath(
      query.isEmpty ? normalized.path : '${normalized.path}?$query',
    );
  }

  PageRouteInfo? _coldStartHomeForTab({
    required bool preferUpdatesBranch,
    HomeTab? preferHomeTab,
  }) {
    final tab = preferHomeTab ?? (preferUpdatesBranch ? HomeTab.inbox : null);
    if (tab == null) return null;
    return switch (tab) {
      HomeTab.inbox => HomeRoute(
        children: [
          inboxTabShell(
            children: [
              InboxRoute(initialTab: kInboxTabReceipts),
            ],
          ),
        ],
      ),
      HomeTab.work => HomeRoute(
        children: [
          workTabShell(children: [const MyWorkRoute()]),
        ],
      ),
      _ => null,
    };
  }

  @override
  Future<void> openFromUpdate(AttentionReceipt receipt) {
    final link = attentionDestination(receipt).toString();
    final branchTab = receipt.surface == AttentionSurface.myWork
        ? HomeTab.work
        : HomeTab.inbox;
    return openFromNotificationLink(link, preferHomeTab: branchTab);
  }

  @override
  Future<void> openMyPeople() => _openFriends();

  @override
  Future<void> openInvitations() =>
      _openFriends(initialTab: kHomeTabInvitations);

  @override
  Future<void> openPeopleWithoutAccounts() =>
      _openFriends(initialTab: kHomeTabPeopleWithoutAccounts);

  @override
  Future<void> openBlockedUsers() => _openFriends(blocked: true);

  Future<void> _openFriends({String? initialTab, bool blocked = false}) async {
    // Also close pageless routes (e.g. the block sheet above a profile).
    popUntilRouteWithName(HomeRoute.name);
    final tabs = innerRouterOf<TabsRouter>(HomeRoute.name);
    final index = HomeTabSpec.forTab(HomeTab.me).index;
    final branch = tabs?.stackRouterOfIndex(index);
    if (branch == null) {
      await navigate(peopleHome(initialTab: initialTab, blocked: blocked));
      return;
    }
    // Keep the mounted Home and Profile alive. Navigating Home again
    // replaces the shell while its child navigator is still updating.
    tabs?.setActiveIndex(index);
    await branch.navigate(FriendsRoute(initialTab: initialTab));
    if (blocked) await branch.navigate(const BlockedUsersRoute());
  }

  // AppNavigator intents: each keeps the push / navigate / replace semantics
  // its call sites had when they built the route themselves.

  @override
  BuildContext? get rootContext => navigatorKey.currentContext;

  @override
  int? get activeHomeTabIndex =>
      innerRouterOf<TabsRouter>(HomeRoute.name)?.activeIndex;

  @override
  Future<void> openHomeTab(HomeTab tab) async {
    if (tab == HomeTab.network) return openMyPeople();
    await navigate(homeForTab(tab));
  }

  @override
  Future<void> openMyProfile() => openHomeTab(HomeTab.me);

  @override
  Future<void> openBeacon(
    String id, {
    String? entry,
    String? viewTab,
    String? threadId,
    String? messageId,
    String? peopleTabAttention,
    BeaconKind? kind,
  }) => push(
    _beaconDetailRoute(
      id: id,
      kind: kind,
      entry: entry,
      viewTab: viewTab,
      threadId: threadId,
      messageId: messageId,
      peopleTabAttention: peopleTabAttention,
    ),
  );

  @override
  Future<void> navigateToBeacon(
    String id, {
    String? entry,
    BeaconKind? kind,
  }) async {
    await navigate(_beaconDetailRoute(id: id, kind: kind, entry: entry));
  }

  PageRouteInfo _beaconDetailRoute({
    required String id,
    BeaconKind? kind,
    String? entry,
    String? viewTab,
    String? threadId,
    String? messageId,
    String? peopleTabAttention,
  }) {
    if (kind == BeaconKind.post) {
      return PostViewRoute(
        id: id,
        entry: entry,
        viewTab: viewTab,
        threadId: threadId,
        messageId: messageId,
        peopleTabAttention: peopleTabAttention,
      );
    }
    return BeaconViewRoute(
      id: id,
      entry: entry,
      viewTab: viewTab,
      threadId: threadId,
      messageId: messageId,
      peopleTabAttention: peopleTabAttention,
    );
  }

  @override
  Future<void> openBeaconLobby(String beaconId) =>
      push(BeaconLobbyRoute(beaconId: beaconId));

  @override
  Future<void> forwardBeacon(String beaconId, {String? tags}) =>
      push(ForwardBeaconRoute(beaconId: beaconId, tags: tags));

  @override
  Future<void> createBeacon({
    String draftId = '',
    String editId = '',
    String initialTab = '',
    String forwardToUserId = '',
    String parentBeaconId = '',
    String sourceMessageId = '',
    String forkSourceId = '',
    String forkPlanTimes = '',
    List<String> forkFactIds = const [],
    Set<String> initialRecipientIds = const {},
    Map<String, String> initialNotes = const {},
    void Function(Set<String>, Map<String, String>)? onRecipientsChanged,
    VoidCallback? onPublished,
  }) => push(
    BeaconCreateRoute(
      draftId: draftId,
      editId: editId,
      initialTab: initialTab,
      forwardToUserId: forwardToUserId,
      parentBeaconId: parentBeaconId,
      sourceMessageId: sourceMessageId,
      forkSourceId: forkSourceId,
      forkPlanTimes: forkPlanTimes,
      forkFactIds: forkFactIds,
      initialRecipientIds: initialRecipientIds,
      initialNotes: initialNotes,
      onRecipientsChanged: onRecipientsChanged,
      onPublished: onPublished,
    ),
  );

  @override
  Future<void> createPost({
    String draftId = '',
    String forwardToUserId = '',
    Set<String> initialRecipientIds = const {},
    void Function(Set<String>, Map<String, String>)? onRecipientsChanged,
    VoidCallback? onPublished,
  }) => push(
    PostCreateRoute(
      draftId: draftId,
      forwardToUserId: forwardToUserId,
      initialRecipientIds: initialRecipientIds,
      onRecipientsChanged: onRecipientsChanged,
      onPublished: onPublished,
    ),
  );

  @override
  Future<void> openProfile(String id) => push(ProfileViewRoute(id: id));

  @override
  Future<void> openStatements() => push(const StatementsRoute());

  @override
  Future<void> openIgnoredForwardsSetting() =>
      push(SettingsRoute(showIgnoredForwards: true));

  @override
  Future<void> openPeopleTags() => push(const PeopleTagsRoute());

  @override
  Future<void> openInboxWatching({String? highlightBeaconId}) =>
      push(InboxWatchingRoute(highlightBeaconId: highlightBeaconId));

  @override
  Future<void> openInboxWatchingFromHome(String beaconId) async {
    await replaceAll([
      HomeRoute(
        children: [
          inboxTabShell(children: [InboxRoute()]),
        ],
      ),
    ]);
    await push(InboxWatchingRoute(highlightBeaconId: beaconId));
  }

  @override
  Future<void> openRecover() => push(RecoverRoute());

  @override
  Future<void> resetToRecover() => replaceAll([RecoverRoute()]);

  @override
  Future<void> resetToLogin() => replaceAll([const AuthLoginRoute()]);

  @override
  Future<void> resetToHome({HomeTab? tab}) =>
      replaceAll([if (tab == null) const HomeRoute() else homeForTab(tab)]);

  @override
  Future<T?> pushPath<T extends Object?>(
    String path, {
    bool includePrefixMatches = false,
    OnNavigationFailure? onFailure,
  }) {
    final uri = Uri.parse(path);
    final transformed = _transformDeepLink(uri);
    // Ordinary path pushes keep their existing semantics; a raw hash URL
    // must use the destination extracted by the same pipeline as cold links.
    return super.pushPath<T>(
      _hasHashPath(uri) ? transformed.toString() : path,
      includePrefixMatches: includePrefixMatches,
      onFailure: onFailure,
    );
  }

  @override
  Future<void> openPath(String path) async {
    // Pushing the absolute Field path builds a second Home. Switch the
    // existing branch instead so the caller's selection and camera survive.
    if (path.startsWith('$kPathConstellation/overview/')) {
      final branch = innerRouterOf<TabsRouter>(
        HomeRoute.name,
      )?.innerRouterOf<StackRouter>(constellationTabShell.name);
      if (branch != null) {
        await branch.push(
          FieldDashboardRoute(section: Uri.parse(path).pathSegments.last),
        );
        return;
      }
    }
    if (path == kPathConstellation) {
      final tabs = innerRouterOf<TabsRouter>(HomeRoute.name);
      if (tabs != null) {
        popUntilRouteWithName(HomeRoute.name);
        tabs.setActiveIndex(HomeTabSpec.forTab(HomeTab.constellation).index);
        return;
      }
    }
    await pushPath(path, includePrefixMatches: true, onFailure: _logger.fine);
  }

  @override
  Future<void> popOrGoHome([Object? result]) async {
    if (!await maybePop(result)) {
      await replaceAll([const HomeRoute()]);
    }
  }

  @override
  Future<void> leavePostDetail({bool retargetOwnerHomeTab = false}) async {
    const ownerTab = HomeTab.conversations;
    if (canPop()) {
      await maybePop();
    } else {
      await resetToHome(tab: ownerTab);
      return;
    }
    if (!retargetOwnerHomeTab) return;
    final ownerIndex = HomeTabSpec.forTab(ownerTab).index;
    if (activeHomeTabIndex != ownerIndex) {
      await openHomeTab(ownerTab);
    }
  }

  @override
  Future<void> leaveRequestDetail({bool retargetOwnerHomeTab = false}) async {
    const ownerTab = HomeTab.work;
    if (canPop()) {
      // The Request screen's PopScope vetoes maybePop (and re-enters its own
      // leave); the draft was confirmed by the caller, so remove the page directly.
      removeLast();
    } else {
      await resetToHome(tab: ownerTab);
      return;
    }
    if (!retargetOwnerHomeTab) return;
    final ownerIndex = HomeTabSpec.forTab(ownerTab).index;
    if (activeHomeTabIndex != ownerIndex) {
      await openHomeTab(ownerTab);
    }
  }

  Uri _notificationUriFromRaw(String raw) {
    final idx = raw.indexOf('/#/');
    final s = idx == -1 ? raw : raw.substring(idx + 2);
    return Uri.parse(s.startsWith('/') ? s : '/$s');
  }
}

class _ReevaluateFromStreams extends ChangeNotifier {
  final _subscriptions = <StreamSubscription<dynamic>>[];

  _ReevaluateFromStreams(List<Stream<dynamic>> streams) {
    for (final stream in streams) {
      _subscriptions.add(stream.listen((_) => notifyListeners()));
    }
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}
