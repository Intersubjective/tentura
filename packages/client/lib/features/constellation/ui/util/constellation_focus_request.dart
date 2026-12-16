import 'constellation_viewer_request.dart';

/// A beacon another screen asked the map to select, e.g. a Post's «Показать
/// на поле». The map takes it once its field is loaded.
final class ConstellationFocusRequest
    extends ConstellationViewerRequest<String> {
  ConstellationFocusRequest._();

  static final instance = ConstellationFocusRequest._();

  // ignore: avoid_setters_without_getters -- [pending] is the getter.
  set requested(String beaconId) => request(beaconId);
}
