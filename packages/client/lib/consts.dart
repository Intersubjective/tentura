import 'package:tentura_root/consts.dart';

export 'package:tentura_root/consts.dart';

// Numbers
const kMaxLines = 3;
const kFetchWindowSize = 5;
const kSnackBarDuration = 5;
const kFetchListOffset = 0.9;
const kImageMaxDimension = 600;

/// Hasura select limit of role `user` on table `user` (hasura/metadata.json);
/// a read by ids returns at most this many rows.
const kHasuraUserSelectLimit = 10;

// Strings
//   Routes
const kPathHome = '/home';
const kPathProfile = '/home/profile';
const kPathPeople = '$kPathProfile/people';
const kPathBlockedUsers = '$kPathPeople/blocked';
const kPathGraph = '/graph';
const kPathInviteGenealogy = '/invite-genealogy';

/// When set, [kPathInviteGenealogy] shows the pairwise lineage between the
/// viewer and this target user id (else the viewer's own genealogy).
const kQueryGenealogyWith = 'with';
const kPathForwardsGraph = '/graph/forwards';

/// Query on [kPathForwardsGraph]: the beacon kind's name (`post`), so the
/// title names a Post correctly before the beacon has loaded (#501).
const kQueryForwardsGraphKind = 'kind';
const kPathRating = '/rating';
const kPathSignIn = '/sign/in';
const kPathSignUp = '/sign/up';
const kPathRecover = '/recover-seed';
const kPathAcceptInvite = '/accept-invite';
const kPathSettings = '/settings';
const kPathSignInMethods = '/settings/sign-in-methods';

/// The viewer's saved facts, opened from the own profile.
const kPathMyFacts = '/my-facts';

/// Flash after Settings credential link redirect (`google`, `email`, `conflict`).
const kQueryCredentialLinked = 'linked';
const kPathComplaint = '/complaint';
const kPathInbox = '/home/inbox';
const kPathConversations = '/home/conversations';

/// Product-vocabulary path aliases for legacy bookmarks (#1106).
const kPathHomePostsAlias = '/home/posts';
const kPathHomeActivityAlias = '/home/activity';
const kPathHomePeopleAlias = '/home/people';
const kPathProfileTabAlias = '/profile';
const kPathInboxRejected = '$kPathInbox/rejected';
const kPathInboxTriage = '$kPathInbox/triage';
const kPathInboxWatching = '$kPathInbox/watching';
const kPathInboxHistory = '$kPathInbox/history';

/// Query on [InboxWatchingRoute]: scroll to and highlight this beacon once.
const kQueryInboxWatchingHighlight = 'highlightBeaconId';
const kPathUpdates = '/home/updates';
const kPathNotifications = '/notifications';
const kPathNotificationSettings = '/settings/notifications';
const kPathStatements = '/settings/statements';
const kPathChatBackground = '/settings/chat-background';

/// Retired; leads to [kPathStatements].
const kPathRoutingMute = '/settings/routing-mute';
const kPathPeopleTags = '/settings/people-tags';
const kPathPeopleAutoTag = '/settings/people-tags/auto/:kind';
const kPathPeopleTag = '/settings/people-tags/:tagId';
const kPathDebugSettings = '/settings/debug';
const kPathMyWork = '/home/work';
const kPathConstellation = '/home/constellation';
const kPathNetwork = '/home/network';
const kPathBeaconNew = '/beacon/new';
const kPathPostNew = '/post/new';
const kPathBeaconView = '/beacon/view';
const kPathBeaconLobby = '/beacon/lobby';
const kPathBeaconViewAll = '/beacon/all';
const kPathBeaconInvolvedAll = '/beacon/involved';
const kPathForwardBeacon = '/forward';
const kPathForwardPerson = '/forward-person';
const kPathProfileEdit = '/profile/edit';
const kPathProfileView = '/profile/view';
const kQueryHomeTab = 'tab';
const kHomeTabInvitations = 'invitations';
const kHomeTabPeopleWithoutAccounts = 'people-without-accounts';

/// Inbox primary tab query value for the folded Updates / receipts feed.
const kInboxTabReceipts = 'receipts';

/// Activity opens the statement revision named by one of these, as the
/// server's notifications link to it.
const kQueryStatementReview = 'statementReview';
const kQueryStatementResponse = 'statementResponse';

const kQueryIsDeepLink = 'is_deep_link';

/// Query param for opening the beacon create screen in server-draft edit mode.
const kQueryBeaconDraftId = 'draft_id';

/// Initial focus on beacon create: `info` (default), [kBeaconCreateTabImage],
/// or [kBeaconCreateTabRecipients].
///
/// `image` opens the Images editor on the Info tab (sheet / inline section),
/// not a separate TabBar tab.
const kQueryBeaconCreateTab = 'tab';

/// [kQueryBeaconCreateTab] value — open the Recipients tab.
const kBeaconCreateTabRecipients = 'recipients';

/// [kQueryBeaconCreateTab] value — focus the Images editor on the Info tab.
const kBeaconCreateTabImage = 'image';

/// Preselect a recipient when opening beacon create from a profile action.
const kQueryBeaconForwardTo = 'forward_to';

/// Parent request id when creating a nested child request.
const kQueryBeaconParentId = 'parent_id';

/// Source General message id when promoting a child request from chat.
const kQueryBeaconSourceMessageId = 'source_message_id';

/// Request id «Create from this request» copies (#493).
const kQueryBeaconForkFrom = 'fork_from';

/// Plan step times chosen for a «Create from this request» copy (#607), so a
/// web reload of the copy keeps them. Empty: the copy goes without the plan.
const kQueryBeaconForkPlan = 'fork_plan';

/// Source fact ids ticked for a «Create from this request» copy (fact
/// continuity §6.4), so a web reload still brings them.
const kQueryBeaconForkFacts = 'fork_facts';

/// Query param for opening the beacon edit screen for an open (published) beacon.
const kQueryBeaconEditId = 'edit_id';

/// Optional initial operational tab: `threads`, `people`, `log`.
const kQueryBeaconViewTab = 'tab';

/// [kQueryBeaconViewTab] value — open the NOW surface.
const kBeaconViewTabNow = 'now';

/// [kQueryBeaconViewTab] value — open the People surface.
const kBeaconViewTabPeople = 'people';

/// Legacy People-tab alias used by My Work “review offers” deep links.
const kBeaconViewTabHelpOffers = 'help_offers';

/// [kQueryBeaconViewTab] value — open the Chat surface (expanded split selection).
const kBeaconViewTabThreads = 'threads';

/// [kQueryBeaconViewTab] value — open the Plan surface (#220).
const kBeaconViewTabPlan = 'plan';

/// With [kQueryBeaconViewTab]=`plan`: the plan step whose card opens once
/// the plan has loaded (notification deep links, #220).
const kQueryPlanStepId = 'step';

/// With [kQueryBeaconViewTab]=`plan`: the page open over the plan,
/// [kPlanPageHistory] or [kPlanPageEdit]. In the URL so browser back closes
/// it instead of leaving the Request.
const kQueryPlanPage = 'page';

/// [kQueryPlanPage] value — the plan history.
const kPlanPageHistory = 'history';

/// [kQueryPlanPage] value — the plan editor.
const kPlanPageEdit = 'edit';

/// With [kQueryPlanPage]=[kPlanPageHistory]: the revision to open.
const kQueryPlanRevision = 'rev';

/// Pre-threads name of [kBeaconViewTabThreads]; accepted on input only.
const kBeaconViewTabRoomLegacy = 'room';

/// Expanded split / deep-link thread selection (`general` or item id).
const kQueryThreadId = 'thread';

/// When truthy with [kQueryBeaconViewTab]=`people` or `help_offers`, pulse/highlight the People tab until interaction.
const kQueryBeaconPeopleTabAttention = 'people_tab_attention';

/// Exact directed Chat message to hydrate and scroll to from an Updates receipt.
/// This must never be used as a coordination-item identifier.
const kQueryMessageId = 'message';

/// Entry provenance for beacon view resolution (`my_work`, `inbox`, …).
const kQueryBeaconEntry = 'entry';

/// Fact to focus on arrival (the source of a copied fact).
const kQueryFocusFact = 'focus_fact';

/// Profile route `entry=` — which list a profile was opened from, so a wide
/// window can show that list beside it (Material 3 list-detail).
const kQueryProfileEntry = 'entry';

/// [kQueryProfileEntry] value: opened from My people.
const kProfileEntryPeople = 'people';

/// Forward screen query: own tag ids (comma-separated) to preselect.
const kQueryForwardTags = 'tags';

/// [kQueryBeaconEntry] string values (snake_case).
const kBeaconEntryMyWork = 'my_work';
const kBeaconEntryInbox = 'inbox';
const kBeaconEntryForward = 'forward';
const kBeaconEntryRoomNotification = 'room_notification';
const kBeaconEntryDeepLink = 'deep_link';
const kBeaconEntryInvite = 'invite';
const kBeaconEntryUnknown = 'unknown';

/// When false, blocked closure readiness hides author Close (HUD + overflow).
/// Product may enable force-close despite unresolved blockers later.
const kBeaconAllowForceCloseWhenBlocked = false;

/// First part of FQDN: `https://dev.tentura.io` (single public origin).
const kServerName = String.fromEnvironment('SERVER_NAME');

/// Public guide published by the landing site. Unconfigured builds omit it.
final assistantConnectionHelpUri = _readAssistantConnectionHelpUri();

Uri? _readAssistantConnectionHelpUri() {
  const configured = String.fromEnvironment('ASSISTANT_CONNECTION_HELP_URL');
  final uri = Uri.tryParse(configured);
  return uri != null &&
          (uri.scheme == 'https' || uri.scheme == 'http') &&
          uri.host.isNotEmpty
      ? uri
      : null;
}

/// True when the app runs under `integration_test` (flutter drive). Set via
/// `--dart-define=QA_INTEGRATION_TEST_MODE=true`; never in production builds.
///
/// Effects:
/// - web top-level navigations to the static landing (unauthenticated bounce,
///   post-sign-out redirect) are suppressed — they unload the page, which
///   kills an integration_test run mid-flight;
/// - the startup `ensureSemantics()` call is skipped — its SemanticsHandle is
///   never disposed, which fails flutter_test's end-of-test verification;
/// - [MediaQueryData.disableAnimations] is forced on so repeating progress /
///   attention animations cannot hang [WidgetTester.pumpAndSettle].
const kQaIntegrationTestMode = bool.fromEnvironment(
  'QA_INTEGRATION_TEST_MODE',
);

/// Enables web semantics while [kQaIntegrationTestMode] is on — for WebDriver
/// harnesses that assert on DOM semantics, not flutter_test integration runs.
const kQaWebDriverSemantics = bool.fromEnvironment('QA_WEBDRIVER_SEMANTICS');

/// Share URL for invitation codes — `/invite/I…` on the public origin.
///
/// An unconfigured build (no `SERVER_NAME`) falls back to a localhost origin so
/// the link is never a bare relative path that cannot be opened or scanned.
Uri inviteShareUri(String invitationId) {
  final origin = kServerName.isEmpty ? 'http://localhost' : kServerName;
  return Uri.parse(origin).replace(path: '/invite/$invitationId');
}

/// Resolves a server-relative link (e.g. `/invite/<code>?r=<id>`) against the
/// server origin so a copied link or QR code opens for its recipient.
Uri serverAbsoluteUri(String link, {String base = kServerName}) =>
    Uri.parse(base).resolveUri(Uri.parse(link));

/// WebSocket server base URL; defaults to [kServerName].
/// In dev without a reverse proxy, set to the Tentura API directly
/// (e.g. `http://localhost:2080`) since Flutter's dev server cannot proxy WS.
const kWsServerName = String.fromEnvironment(
  'WS_SERVER_NAME',
  // Static analysis sees kServerName as empty; configured builds do not.
  // ignore: avoid_redundant_argument_values
  defaultValue: kServerName,
);

/// First part of FQDN: `https://image.server.name`
const kImageServer = String.fromEnvironment('IMAGE_SERVER');

const kAvatarPlaceholderUrl =
    '$kImageServer/$kImagesPath/placeholder/avatar.$kImageExt';

const kBeaconPlaceholderUrl =
    '$kImageServer/$kImagesPath/placeholder/beacon.$kImageExt';

/// Uploaded images are retrieved from the application's authenticated route.
String serverImageUrl({required String authorId, required String imageId}) =>
    '$kServerName$kPathImageDownload/$authorId/$imageId.$kImageExt';

/// Resolves server-provided relative paths and stops credentials from going
/// to image URLs on another origin.
Uri? uploadedImageDownloadUri(String url) {
  final raw = Uri.tryParse(url);
  if (raw == null) return null;
  final server = Uri.parse(kServerName);
  final uri = server.resolveUri(raw);
  return uri.scheme == server.scheme &&
          uri.authority == server.authority &&
          uri.path.startsWith('$kPathImageDownload/') &&
          !uri.path.startsWith('$kPathImageDownload/placeholder/')
      ? uri
      : null;
}

// Others

final kInvitationCodeRegExp = RegExp('I[a-f0-9]{0,12}');

/// Gate for every client entry point that lets a user create a Post.
const kPostsEnabled = true;

/// Gate for every client entry point that starts budding a Request from a
/// Post (post→Request budding plan §0; unit E3 flips it).
const kPostBuddingEnabled = true;

/// Ticking more members than this in the bud invite step shows a warning.
const kPostBudInviteWarningAbove = 5;

/// Enables the «Who'll take it?» (baton) start action.
const kBatonEnabled = true;

/// Enables the «Together with…» baton answer path (baton together plan C2–C6).
const kBatonTogetherEnabled = true;

/// Enables every client entry point of private people tags (#699, phase 1).
const kPeopleTagsEnabled = true;

/// Shows the setting for activity on the Field. Off until the Field draws
/// activity: the server read is behind `FIELD_ACTIVITY_ENABLED`.
const kFieldActivityEnabled = false;

/// Enables private Field entries for people who are not on Tentura yet.
const kPhantomsEnabled = true;

/// Gate for field membership without a Request (people tags #699): visible,
/// bond and temporary people join the Constellation field on their own and
/// the render cap follows the tag priority. Enabled by phase 1.
const kFieldMembershipV2Enabled = true;

/// Gate for the Field Arrange menu (people tags #699, unit D2): the Arrange
/// sheet replaces the Rearrange / Reset buttons, Reset becomes an undoable
/// one-call action, and Ctrl/Cmd+Z undo / redo shortcuts and the nearest-ring
/// caption while dragging are on. Enabled by the phase-2 release (R2).
const kFieldArrangeV2Enabled = true;

/// Gate for semantic zoom (people tags #699, unit E1): the close / district /
/// overview levels reach the whole map and the below-0.3 «bare» cut-off goes.
/// Enabled by the phase-3 release (R3), together with the 400-person render cap.
const kFieldSemanticZoomEnabled = true;
