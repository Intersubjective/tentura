//
// Numbers
//

const kSeedLength = 32;

const kPublicKeyLength = 44;

const kIdLength = 13;

const kTitleMinLength = 3;

const kTitleMaxLength = 32;

/// Min length of complaint details after trim (client form and server).
const kComplaintDetailsMinLength = 3;

/// Max capability slugs on a help offer (offer-help dialog / server validation).
const kMaxHelpOfferHelpTypes = 4;

/// Max UTF-16 length of `beacon_help_offer.role_label` after trim.
const kMaxHelpOfferRoleLabelLength = kTitleMaxLength;

/// Public @mention handle (`user.handle`): 3–30 chars, `[a-z0-9_]`, optional.
const kUserHandleMinLength = 3;

const kUserHandleMaxLength = 30;

/// Normalized (lowercase) pattern for validation after trim.
final RegExp kUserHandleRegExp = RegExp(
  '^[a-z0-9_]{$kUserHandleMinLength,$kUserHandleMaxLength}\$',
);

bool isValidUserHandleFormat(String trimmedLowercase) =>
    kUserHandleRegExp.hasMatch(trimmedLowercase);

/// Decimal revision strings on realtime invalidation hints (no sign or spaces).
final RegExp kDecimalRevisionPattern = RegExp(r'^[0-9]+$');

/// Beacon `title` only (user/profile [kTitleMaxLength] remains shorter).
const kBeaconTitleMaxLength = 60;

const kDescriptionMaxLength = 2_048;

/// Beacon `description` — same cap as [kDescriptionMaxLength] (matches DB `beacon.description` check).
const int kBeaconDescriptionMaxLength = kDescriptionMaxLength;

const int kRatingSector = 100 ~/ 4;

/// In seconds
const kJwtExpiresIn = 3_600;

const kAuthJwtExpiresIn = 30;

/// Web session cookie lifetime (seconds). Default 30 days.
const int kSessionExpiresIn = 30 * 24 * 3600;

/// OAuth state cookie lifetime (seconds).
const kOAuthStateExpiresIn = 600;

/// HttpOnly session cookie on the app host (`__Host-` prefix rules).
const kCookieSessionName = '__Host-tentura_session';

/// Short-lived OAuth transaction cookie (PKCE verifier + state).
const kCookieOAuthStateName = '__Host-tentura_oauth';

/// Lifetime of the "create a new profile?" question after an OIDC sign-in
/// (seconds).
const kOidcConfirmationExpiresIn = 600;

/// Verified identity waiting for the person to confirm a new profile.
const kCookieOidcConfirmationName = '__Host-tentura_oidc_confirm';

const kRequestTimeout = 15;

const kUserOfflineAfterSeconds = 3;

/// In hours
const int kInvitationDefaultTTL = 24 * 7;

//
// Strings
//
const kAppTitle = 'Tentura';

/// Wire message identifying a contact import row that can be retried.
const kContactImportRetryMessage = 'Could not import this contact. Try again.';

/// Cache-busted PWA / apple-touch / notification icons at the site root.
/// Kept out of `/app-assets/<version>/` so landing, FCM SW, and install UI
/// share one URL. Rename the files (and these consts) when the artwork changes.
const kPathWebAppIcon192 = '/tentura-icon-192.png';

/// Beacon detail screen (client Auto Route).
const kPathBeaconView = '/beacon/view';

/// Post detail screen (client Auto Route).
const kPathPostView = '/post/view';

/// Request Questions screen (client Auto Route; internally the lobby).
const kPathBeaconQuestions = '/beacon/questions';

/// Post-close review contributions screen (client Auto Route).
const kPathReviewContributions = '/beacon/review';
const kPathWebSocketEndpoint = '/api/v2/ws';
const kPathGraphQLEndpoint = '/api/v1/graphql';
const kPathGraphQLEndpointV2 = '/api/v2/graphql';

const kPathImageDownload = '/api/v2/images';

/// Authenticated binary download for beacon room message file attachments (not images).
const kPathRoomAttachmentDownload = '/api/v2/room-attachments';
const kPathFirebaseSwJs = '/firebase-messaging-sw.js';
const kPathPrivacyPolicy = '/privacy';
const kPathAiAssistantTerms = '/terms/ai-assistants';

const String kUserAgent = kAppTitle;

const kContentTypeHtml = 'text/html';
const kContentTypeJpeg = 'image/jpeg';

/// Maximum file size for an image upload, including a private photo pick.
const kMaxImageUploadBytes = 10 * 1024 * 1024;

/// Bound decoder and BlurHash work while allowing a 1024×1024 private avatar.
const kMaxPrivateAvatarPixels = 1024 * 1024;

/// The API rejection for a JPEG that exceeds [kMaxPrivateAvatarPixels].
const kPrivateAvatarDimensionsError = 'JPEG dimensions are too large';
const kContentApplicationJson = 'application/json';
const kContentApplicationJavaScript = 'application/javascript';
const kContentApplicationFormUrlencoded = 'application/x-www-form-urlencoded';

const kHeaderEtag = 'Etag';
const kHeaderAccept = 'Accept';
const kHeaderUserAgent = 'User-Agent';
const kHeaderContentType = 'Content-Type';
const kHeaderAuthorization = 'Authorization';
const kHeaderAuthAttemptId = 'X-Tentura-Auth-Attempt-Id';
const kHeaderQueryContext = 'X-Hasura-Query-Context';

const kImageExt = 'jpg';
const kImagesPath = 'images';

/// Private attachment blobs (served only via [kPathRoomAttachmentDownload]).
const kRoomAttachmentsPath = 'room_attachments';

//
// Feature UI gates (compile-time; flip to re-enable)
//

/// Context / “topics” dropdown on beacon create/edit (`ContextDropDown`).
const kShowBeaconCreateContextSelector = false;

/// Beacon context (“category”) on list cards, tiles, forward strip, tombstones.
const kShowBeaconCardContextCategory = false;
