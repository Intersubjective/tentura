import '../../support/phone_surface.dart';
import 'request_tabs_scroll_scenario.dart';

// Sibling matrix. The web entrypoint runs these same cases; only the browser
// run is evidence for actual input, scrolling, semantics and page lifecycle.
// * Input: touch in _touchHistory and the title/Overview case, mouse in the
//   helper round trip, trusted typing and dismissal in _browserKeyboard.
// * Callers: BeaconViewScreen is the only BeaconSurfaceTabs caller. Compact
//   detail below; wide list/detail in request_desktop_split_test.dart. Cards,
//   sheets and lists do not host the Request Discussion or its tab strip.
// * Role/state: author first open and send; admitted helper open/enoughHelp
//   writable, closed read-only; pending invite decisions vs outsider showcase.
//   Archive is N/A as a separate detail state: beacon_archive.graphql writes
//   the viewer's My Work membership, not a BeaconStatus or room access change.
//   Post shares BeaconRoomSurface but has no Request tabs or Overview: its
//   title opens Post info in PostViewScreen, so the Request geometry and tab
//   transitions are N/A (see archived_post_room_test.dart for Post access).
// * Freshness: cold wire open, own RoomMessageCreate, remote invalidation
//   while hidden in _browserKeyboard, direct link/reload/Back in _requestLinks.
// * Network: immediate snapshot vs held first read through the shared gate.
// * Dimensions/locales: RU and EN at 375×667 below; the web entrypoint also
//   registers the space checks at 320×568 and 390×844, and RU 2× at 375×667.
void main() {
  requestPhoneSpaceScenario(kPhoneSurface);
  requestPhoneContentScenario();
}
