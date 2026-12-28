export 'package:tentura_root/domain/constellation/constellation_geometry.dart';

/// Server-side transport guard rails for the constellation field (§5.2 / N2).
const kConstellationPeerCap = 400;
const kConstellationForeignPhantomCap = 50;
const kConstellationRequestCap = 150;

/// Most operations one `constellationAnchorsApply` batch may hold.
const kConstellationAnchorBatchCap = 400;

/// Candidates examined per readability batch of the discoverable keyset scan.
const kConstellationDiscoverableScanBatch = kConstellationRequestCap + 1;

/// Most Requests one targeted `constellationFieldRequests` read returns
/// (#671); the client asks for the few a burst of hints named.
const kConstellationFieldRequestsByIdsCap = 20;

/// Max characters of a Post's root message shown on its field card.
const kConstellationPostExcerptLength = 140;

/// MeritRank context pinned for the constellation field (D14 / A2).
const kConstellationContext = '';

/// Live activity on the Field: slots that began in the last minute.
const kConstellationActivityLiveSlot = Duration(seconds: 10);
const kConstellationActivityLiveSpan = Duration(seconds: 60);

/// Replayed activity on the Field: slots that began in the last day.
const kConstellationActivityReplaySlot = Duration(minutes: 15);
const kConstellationActivityReplaySpan = Duration(hours: 24);

/// Most rows one activity read returns, the newest ones.
const kConstellationActivityEventCap = 1000;

/// Most distinct objects one activity read asks about.
const kConstellationActivityByIdsCap = 400;

/// Activity reads one viewer may make, per server process.
const kConstellationActivityLiveReads = 6;
const kConstellationActivityLiveReadPeriod = Duration(minutes: 1);
const kConstellationActivityReplayReads = 10;
const kConstellationActivityReplayReadPeriod = Duration(hours: 1);
