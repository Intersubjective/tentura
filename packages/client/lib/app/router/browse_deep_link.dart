import 'package:auto_route/auto_route.dart';
import 'package:tentura/consts.dart';

import 'beacon_view_route_normalizer.dart';
import 'home_tab_branches.dart';
import 'root_router.gr.dart';

/// Canonical root browse stack resolved from a canonical or legacy URL.
final class BrowseDeepLinkStack {
  const BrowseDeepLinkStack({
    required this.home,
    required this.detail,
    this.dialog,
  });

  final HomeRoute home;
  final PageRouteInfo detail;

  /// Opens over [detail], which its URL does not name.
  final PageRouteInfo? dialog;
}

/// Rewrites legacy `/graph/:personId` trust-graph URLs to the Field tab (#892).
///
/// Forwards graph URLs (`/graph/forwards/...`) are unchanged.
Uri transformLegacyTrustGraphDeepLink(Uri uri) {
  final graphId = _singleId(uri.path, kPathGraph);
  if (graphId == null) return uri;
  return uri.replace(path: kPathConstellation);
}

/// Centralized typed-stack builder for mutually navigable browse details.
///
/// Only canonical root detail URLs (e.g. `/beacon/view/:id`,
/// `/profile/view/:id`) resolve here; each gets a semantic Home source.
BrowseDeepLinkStack? buildBrowseDeepLinkStack(Uri input) {
  final resolved = _detailFor(input);
  if (resolved == null) return null;
  final spec = HomeTabSpec.forTab(resolved.owner);
  final forwardToId = _singleId(input.path, kPathForwardPerson);
  return BrowseDeepLinkStack(
    home: HomeRoute(
      children: [
        spec.shell(children: [spec.rootRoute()]),
      ],
    ),
    detail: resolved.route,
    dialog: forwardToId == null
        ? null
        : PersonForwardRoute(personId: forwardToId),
  );
}

({HomeTab owner, PageRouteInfo route})? _detailFor(Uri uri) {
  final path = uri.path;
  final query = Parameters(uri.queryParameters);

  final profileId = _singleId(path, kPathProfileView);
  if (profileId != null) {
    return (
      owner: HomeTab.network,
      // `entry` keeps the Material 3 list-detail source (My people).
      route: ProfileViewRoute(
        id: profileId,
        entry: query.optString(kQueryProfileEntry),
      ),
    );
  }

  final forwardToId = _singleId(path, kPathForwardPerson);
  if (forwardToId != null) {
    return (
      owner: HomeTab.network,
      route: ProfileViewRoute(id: forwardToId),
    );
  }

  final detailPrefixes = [kPathBeaconView, kPathPostView];
  for (final prefix in detailPrefixes) {
    final beaconMatch = RegExp(
      '^${RegExp.escape(prefix)}/([^/]+)(?:/thread/([^/]+))?\$',
    ).firstMatch(path);
    if (beaconMatch == null) continue;
    final beaconId = beaconMatch.group(1)!;
    if (_isUnsubstitutedPathParam(beaconId)) continue;
    final pathThreadId = beaconMatch.group(2);
    final normalized = normalizeBeaconViewRouteQuery(
      pathThreadId: pathThreadId,
      incomingQuery: uri.queryParameters,
    );
    final q = normalized.queryParameters;
    final operational = beaconViewOperationalFromNormalized(normalized);
    final route =
        (prefix == kPathPostView
                ? PostViewRoute(
                    id: beaconId,
                    deepLinkQuery: q[kQueryIsDeepLink],
                    viewTab: q[kQueryBeaconViewTab],
                    peopleTabAttention: q[kQueryBeaconPeopleTabAttention],
                    entry: q[kQueryBeaconEntry],
                    threadId: q[kQueryThreadId],
                    messageId: q[kQueryMessageId],
                    children: [operational],
                  )
                : BeaconViewRoute(
                    id: beaconId,
                    deepLinkQuery: q[kQueryIsDeepLink],
                    viewTab: q[kQueryBeaconViewTab],
                    peopleTabAttention: q[kQueryBeaconPeopleTabAttention],
                    entry: q[kQueryBeaconEntry],
                    threadId: q[kQueryThreadId],
                    messageId: q[kQueryMessageId],
                    children: [operational],
                  ))
            as PageRouteInfo;
    final owner = prefix == kPathPostView
        ? HomeTab.conversations
        : HomeTab.work;
    return (owner: owner, route: route);
  }

  final beaconAllId = _singleId(path, kPathBeaconViewAll);
  if (beaconAllId != null) {
    return (owner: HomeTab.work, route: BeaconRoute(id: beaconAllId));
  }
  final involvedId = _singleId(path, kPathBeaconInvolvedAll);
  if (involvedId != null) {
    return (
      owner: HomeTab.work,
      route: InvolvedBeaconRoute(id: involvedId),
    );
  }

  final forwardsGraphId = _singleId(path, kPathForwardsGraph);
  if (forwardsGraphId != null) {
    return (
      owner: HomeTab.network,
      route: ForwardsGraphRoute(
        focus: forwardsGraphId,
        helpOffererId: query.optString('committer'),
        helpOffererName: query.optString('committerName'),
        kind: query.optString(kQueryForwardsGraphKind),
      ),
    );
  }
  if (path == kPathInviteGenealogy) {
    return (
      owner: HomeTab.network,
      route: InviteGenealogyRoute(
        targetId: query.optString(kQueryGenealogyWith),
      ),
    );
  }
  if (path == kPathRating) {
    return (owner: HomeTab.network, route: const RatingRoute());
  }
  if (path == kPathInboxRejected) {
    return (owner: HomeTab.inbox, route: const InboxRejectedRoute());
  }
  return null;
}

/// Marks a browse detail pushed under Home on a cold initial load (#1105).
///
/// Without this, Post cold reloads leave the wrong Home tab underneath and
/// warm in-app opens must not retarget the tab the person was on.
PageRouteInfo markBrowseStackDetailColdStart(PageRouteInfo detail) {
  switch (detail.routeName) {
    case PostViewRoute.name:
      final args = (detail as PostViewRoute).args!;
      return PostViewRoute(
        id: args.id,
        deepLinkQuery: 'true',
        viewTab: args.viewTab,
        peopleTabAttention: args.peopleTabAttention,
        entry: args.entry,
        threadId: args.threadId,
        messageId: args.messageId,
        children: detail.initialChildren,
      );
    case BeaconViewRoute.name:
      final args = (detail as BeaconViewRoute).args!;
      return BeaconViewRoute(
        id: args.id,
        deepLinkQuery: 'true',
        viewTab: args.viewTab,
        peopleTabAttention: args.peopleTabAttention,
        entry: args.entry,
        threadId: args.threadId,
        messageId: args.messageId,
        children: detail.initialChildren,
      );
    default:
      return detail;
  }
}

bool _isUnsubstitutedPathParam(String segment) =>
    segment == ':id' || segment.startsWith(':');

String? _singleId(String path, String prefix) {
  if (!path.startsWith('$prefix/')) return null;
  final id = path.substring(prefix.length + 1);
  if (id.isEmpty || id.contains('/') || _isUnsubstitutedPathParam(id)) {
    return null;
  }
  return id;
}
