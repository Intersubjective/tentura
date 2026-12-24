import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:logging/logging.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura/app/platform/web_semantics.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/coordinates.dart';
import 'package:tentura/env.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../data/repository/geo_repository.dart';
import '../../data/service/google_geocoding_service.dart';
import '../../data/service/google_maps_errors.dart';
import '../../data/service/google_places_service.dart';
import '../../domain/entity/location.dart';
import '../../domain/entity/place.dart';
import '../../data/service/google_maps_sdk.dart';

final _log = Logger('ChooseLocationDialog');

typedef ChooseLocationCoordinateSelector =
    Future<void> Function(
      Coordinates coordinates, {
      required bool moveCamera,
    });

typedef ChooseLocationMapBuilder =
    Widget Function(
      BuildContext context,
      Coordinates initialCenter,
      Coordinates? selected,
      ChooseLocationCoordinateSelector selectCoordinates,
    );

class ChooseLocationDialog extends StatefulWidget {
  static Future<Location?> show(
    BuildContext context, {
    Coordinates? center,
  }) async {
    if (GeoRepository.mapsKey(GetIt.I<Env>()).isEmpty) {
      return Future.value();
    }
    final result = await showAdaptiveDialog<Location>(
      context: context,
      useSafeArea: false,
      builder: (_) => ChooseLocationDialog(
        center: center == null
            ? null
            : Coordinates(lat: center.lat, long: center.long),
      ),
    );
    FocusManager.instance.primaryFocus?.unfocus();
    return result;
  }

  const ChooseLocationDialog({this.center, this.mapBuilder, super.key});

  final Coordinates? center;
  final ChooseLocationMapBuilder? mapBuilder;

  @override
  State<ChooseLocationDialog> createState() => _ChooseLocationDialogState();
}

class _ChooseLocationDialogState extends State<ChooseLocationDialog> {
  static const _markerId = gmaps.MarkerId('selected-location');
  static const _uuid = Uuid();
  static const _searchDebounce = Duration(milliseconds: 300);

  final _geoRepository = GetIt.I<GeoRepository>();
  final _placesService = GetIt.I<GooglePlacesService>();
  final _geocodingService = GetIt.I<GoogleGeocodingService>();

  gmaps.GoogleMapController? _mapController;
  Timer? _debounce;
  int _searchRevision = 0;
  String? _sessionToken;
  Coordinates? _selected;
  String? _addressLabel;
  List<GooglePlacePrediction> _predictions = const [];
  bool _isSearching = false;
  bool _isResolvingAddress = false;
  bool _webMapsReady = !kIsWeb;
  Timer? _webMapsReadyPoll;
  String? _searchError;

  bool get _mapsConfigured => GeoRepository.mapsKey(GetIt.I<Env>()).isNotEmpty;
  bool? _consent;
  bool _savingConsent = false;

  @override
  void initState() {
    super.initState();
    _selected = _center;
    unawaited(_prepareMaps());
  }

  Future<void> _prepareMaps() async {
    final enabled = await _geoRepository.prepareMaps();
    if (!mounted) return;
    setState(() => _consent = enabled);
    if (enabled && kIsWeb) {
      _pollWebMapsReady();
      suspendWebSemantics();
    }
  }

  Future<void> _allowMaps() async {
    if (_savingConsent) return;
    _savingConsent = true;
    try {
      await _geoRepository.setMapsAndLocationEnabled(true);
      if (mounted) await _prepareMaps();
    } finally {
      _savingConsent = false;
    }
  }

  void _pollWebMapsReady() {
    if (isGoogleMapsJsReady()) {
      _webMapsReady = true;
      return;
    }

    var attempts = 0;
    _webMapsReadyPoll = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) {
        _webMapsReadyPoll?.cancel();
        return;
      }
      attempts++;
      if (isGoogleMapsJsReady()) {
        _webMapsReadyPoll?.cancel();
        setState(() => _webMapsReady = true);
        return;
      }
      if (attempts >= 100) {
        _webMapsReadyPoll?.cancel();
        setState(() {});
      }
    });
  }

  bool get _canRenderGoogleMap {
    if (!_mapsConfigured) return false;
    if (!kIsWeb) return true;
    return _webMapsReady && isGoogleMapsJsReady();
  }

  @override
  void dispose() {
    // Don't call `_mapController?.dispose()` here: the GoogleMap widget
    // already disposes its controller when its own Element unmounts. Doing
    // it twice races with that internal disposal and trips
    // "Maps cannot be retrieved before calling buildView!" in the web
    // plugin, since the first dispose already removed the controller from
    // its registry before the widget's own async dispose looks it up.
    _debounce?.cancel();
    _webMapsReadyPoll?.cancel();
    if (kIsWeb && _consent == true) {
      resumeWebSemantics();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    if (_consent == null) {
      return const Center(child: TenturaCircularProgress());
    }
    if (_consent == false) {
      return TenturaConfirmDialog(
        title: l10n.settingsMapsChoice,
        content: l10n.mapsConsentBody,
        confirmLabel: l10n.mapsConsentAllow,
        cancelLabel: l10n.mapsConsentDecline,
        confirmIdentifier: 'privacy-maps-allow',
        cancelIdentifier: 'privacy-maps-decline',
        onDecision: (allowed) {
          if (allowed) {
            unawaited(_allowMaps());
          } else {
            Navigator.of(context).pop();
          }
        },
      );
    }
    final tt = context.tt;
    final selected = _selected;

    return Dialog.fullscreen(
      child: Scaffold(
        // Opaque header, and the body (map) starts below it: Google's own
        // overlays (e.g. its "can't load Google Maps" dialog) must never sit
        // under the header, where the title would paint over them (#432).
        appBar: AppBar(
          centerTitle: true,
          foregroundColor: tt.text,
          leading: _wrapWebMapOverlay(
            CloseButton(
              key: const Key('ChooseLocation.Close'),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          title: Text(l10n.chooseLocationTitle),
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child:
                  widget.mapBuilder?.call(
                    context,
                    _initialCenter,
                    selected,
                    _selectCoordinates,
                  ) ??
                  _buildMapSurface(selected, l10n),
            ),
            // Positioned (not a bare Stack child) so this overlay's height alone
            // doesn't drive the Stack's own size under StackFit.expand — otherwise
            // the web PointerInterceptor's hit-test catcher div stretches to cover
            // the whole screen instead of just the search bar, and swallows every
            // pointer event before it reaches the GoogleMap platform view below.
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
                  child: _wrapWebMapOverlay(
                    _LocationSearchBar(
                      predictions: _predictions,
                      isSearching: _isSearching,
                      searchError:
                          _searchError ??
                          (!_mapsConfigured
                              ? l10n.chooseLocationMapsKeyMissing
                              : null),
                      mapsEnabled: _mapsConfigured,
                      onQueryChanged: _onQueryChanged,
                      onPredictionSelected: _selectPrediction,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: _LocationConfirmBar(
          selected: selected,
          addressLabel: _addressLabel,
          isResolvingAddress: _isResolvingAddress,
          onConfirm: selected == null
              ? null
              : () {
                  _geoRepository.lastPickedCoordinates = selected;
                  Navigator.of(context).pop(
                    Location(
                      coords: selected,
                      place: _addressLabel == null || _addressLabel!.isEmpty
                          ? null
                          : Place(locality: _addressLabel!),
                    ),
                  );
                },
        ),
      ),
    );
  }

  /// The caller's center, with the empty 0,0 value treated as no center.
  Coordinates? get _center {
    final center = widget.center;
    return center == null || center.isEmpty ? null : center;
  }

  /// A remembered pin or the explicit center: open zoomed in on it.
  Coordinates? get _preferredCenter =>
      _center ?? _geoRepository.lastPickedCoordinates;

  Coordinates get _initialCenter =>
      _preferredCenter ??
      _geoRepository.myCoordinates ??
      _defaultCenterFor(Localizations.localeOf(context));

  /// Never 0,0: a rough regional default by the app locale.
  static Coordinates _defaultCenterFor(Locale locale) =>
      switch (locale.languageCode) {
        'ru' => const Coordinates(lat: 55.7558, long: 37.6173), // Moscow
        _ => const Coordinates(lat: 50.1109, long: 8.6821), // Frankfurt
      };

  Widget _buildMapSurface(Coordinates? selected, L10n l10n) {
    if (!_canRenderGoogleMap) {
      final waitingForScript = _mapsConfigured && kIsWeb && !_webMapsReady;
      final message = !_mapsConfigured
          ? l10n.chooseLocationMapsKeyMissing
          : waitingForScript
          ? l10n.chooseLocationMapLoading
          : l10n.chooseLocationMapUnavailable;

      return ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(context.tt.screenHPadding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (waitingForScript)
                  const TenturaCircularProgress(adaptive: true)
                else
                  Icon(
                    !_mapsConfigured
                        ? Icons.key_off_outlined
                        : Icons.map_outlined,
                    size: context.tt.iconSize * 2,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                SizedBox(height: context.tt.rowGap),
                Text(
                  message,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
    }
    return _buildGoogleMap(selected);
  }

  Widget _buildGoogleMap(Coordinates? selected) {
    return gmaps.GoogleMap(
      initialCameraPosition: gmaps.CameraPosition(
        target: _toGoogleLatLng(_initialCenter),
        zoom: _preferredCenter == null ? 4 : 16,
      ),
      minMaxZoomPreference: const gmaps.MinMaxZoomPreference(2, 19),
      webGestureHandling: kIsWeb ? gmaps.WebGestureHandling.greedy : null,
      markers: {
        if (selected != null)
          gmaps.Marker(
            markerId: _markerId,
            position: _toGoogleLatLng(selected),
            draggable: true,
            onDragEnd: (position) => _selectCoordinates(
              _fromGoogleLatLng(position),
              moveCamera: false,
            ),
          ),
      },
      zoomControlsEnabled: false,
      onMapCreated: (controller) {
        _mapController = controller;
        final myCoordinates = _geoRepository.myCoordinates;
        if (_preferredCenter == null && myCoordinates != null) {
          unawaited(
            controller.animateCamera(
              gmaps.CameraUpdate.newLatLngZoom(
                _toGoogleLatLng(myCoordinates),
                14,
              ),
            ),
          );
        }
      },
      onTap: (position) => _selectCoordinates(
        _fromGoogleLatLng(position),
        moveCamera: false,
      ),
    );
  }

  String _ensureSessionToken() => _sessionToken ??= _uuid.v4();

  void _onQueryChanged(String query) {
    final revision = ++_searchRevision;
    final trimmed = query.trim();
    final l10n = L10n.of(context)!;
    _debounce?.cancel();
    if (trimmed.length < 3) {
      setState(() {
        _predictions = const [];
        _isSearching = false;
        _searchError = null;
      });
      return;
    }

    if (!_mapsConfigured) {
      setState(() {
        _predictions = const [];
        _isSearching = false;
        _searchError = l10n.chooseLocationMapsKeyMissing;
      });
      return;
    }

    final token = _ensureSessionToken();
    setState(() {
      _isSearching = true;
      _searchError = null;
    });
    _debounce = Timer(_searchDebounce, () async {
      try {
        final predictions = await _placesService.autocomplete(
          input: trimmed,
          sessionToken: token,
        );
        if (!mounted || revision != _searchRevision) return;
        setState(() {
          _predictions = predictions;
          _isSearching = false;
          _searchError = null;
        });
      } on Object catch (e, st) {
        _log.warning('Address autocomplete failed', e, st);
        if (!mounted || revision != _searchRevision) return;
        setState(() {
          _predictions = const [];
          _isSearching = false;
          _searchError = _searchErrorMessage(e, l10n);
        });
      }
    });
  }

  /// The user-facing text for a failed search call. A [StateError] is the
  /// service refusing the request; its text is Google's, not the user's
  /// (#432), so only its type is read, never its message.
  static String _searchErrorMessage(Object error, L10n l10n) => switch (error) {
    GoogleMapsKeyMissingError() => l10n.chooseLocationMapsKeyMissing,
    StateError() => l10n.chooseLocationSearchUnavailable,
    _ => l10n.chooseLocationSearchFailed,
  };

  Future<void> _selectPrediction(GooglePlacePrediction prediction) async {
    final l10n = L10n.of(context)!;
    final token = _ensureSessionToken();
    final GoogleResolvedPlace place;
    try {
      place = await _placesService.details(
        placeId: prediction.placeId,
        sessionToken: token,
      );
    } on Object catch (e, st) {
      _log.warning('Place details lookup failed', e, st);
      if (!mounted) return;
      setState(() => _searchError = _searchErrorMessage(e, l10n));
      return;
    }
    if (!mounted) return;
    _sessionToken = null;
    await _setSelectedLocation(
      coordinates: place.coordinates,
      addressLabel: place.addressLabel,
      moveCamera: true,
    );
  }

  Future<void> _selectCoordinates(
    Coordinates coordinates, {
    required bool moveCamera,
  }) async {
    setState(() {
      _selected = coordinates;
      _addressLabel = null;
      _isResolvingAddress = true;
    });

    try {
      final label = await _geocodingService.reverseGeocode(coordinates);
      if (!mounted) return;
      setState(() {
        _addressLabel = label;
        _isResolvingAddress = false;
      });
    } on Object catch (e, st) {
      _log.fine('Reverse geocoding failed', e, st);
      if (!mounted) return;
      setState(() => _isResolvingAddress = false);
    }

    if (moveCamera) {
      await _moveCamera(coordinates);
    }
  }

  Future<void> _setSelectedLocation({
    required Coordinates coordinates,
    required String addressLabel,
    required bool moveCamera,
  }) async {
    setState(() {
      _selected = coordinates;
      _addressLabel = addressLabel;
      _isResolvingAddress = false;
      _predictions = const [];
    });
    if (moveCamera) {
      await _moveCamera(coordinates);
    }
  }

  Future<void> _moveCamera(Coordinates coordinates) async {
    await _mapController?.animateCamera(
      gmaps.CameraUpdate.newLatLngZoom(_toGoogleLatLng(coordinates), 18),
    );
  }

  gmaps.LatLng _toGoogleLatLng(Coordinates coordinates) =>
      gmaps.LatLng(coordinates.lat, coordinates.long);

  Coordinates _fromGoogleLatLng(gmaps.LatLng coordinates) => Coordinates(
    lat: coordinates.latitude,
    long: coordinates.longitude,
  );
}

Widget _wrapWebMapOverlay(Widget child) {
  if (!kIsWeb) {
    return child;
  }
  return PointerInterceptor(child: child);
}

class _LocationSearchBar extends StatelessWidget {
  const _LocationSearchBar({
    required this.predictions,
    required this.isSearching,
    required this.searchError,
    required this.mapsEnabled,
    required this.onQueryChanged,
    required this.onPredictionSelected,
  });

  final List<GooglePlacePrediction> predictions;
  final bool isSearching;
  final String? searchError;
  final bool mapsEnabled;
  final ValueChanged<String> onQueryChanged;
  final Future<void> Function(GooglePlacePrediction) onPredictionSelected;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final showSuggestions = isSearching || predictions.isNotEmpty;
    final showSearchError = searchError != null && searchError!.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TenturaSearchField(
          height: TenturaSpacing.locationSearchBar,
          hintText: l10n.chooseLocationSearchHint,
          enabled: mapsEnabled,
          onChanged: onQueryChanged,
        ),
        if (showSearchError) ...[
          SizedBox(height: tt.rowGap),
          Material(
            elevation: 2,
            color: scheme.errorContainer,
            borderRadius: BorderRadius.circular(tt.cardRadius),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(
                Icons.error_outline,
                color: scheme.onErrorContainer,
              ),
              title: Text(
                searchError!,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onErrorContainer,
                ),
              ),
            ),
          ),
        ],
        if (showSuggestions) ...[
          SizedBox(height: tt.rowGap),
          Material(
            elevation: 6,
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(tt.cardRadius),
            clipBehavior: Clip.antiAlias,
            child: isSearching
                ? ListTile(
                    leading: const SizedBox.square(
                      dimension: 18,
                      child: TenturaCircularProgress(strokeWidth: 2),
                    ),
                    title: Text(l10n.chooseLocationSearching),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final prediction in predictions)
                        ListTile(
                          leading: const Icon(Icons.place_outlined),
                          title: Text(prediction.description),
                          onTap: () => unawaited(
                            onPredictionSelected(prediction),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ],
    );
  }
}

class _LocationConfirmBar extends StatelessWidget {
  const _LocationConfirmBar({
    required this.selected,
    required this.addressLabel,
    required this.isResolvingAddress,
    required this.onConfirm,
  });

  final Coordinates? selected;
  final String? addressLabel;
  final bool isResolvingAddress;
  final VoidCallback? onConfirm;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final selected = this.selected;
    final label = selected == null
        ? l10n.chooseLocationNoneSelected
        : isResolvingAddress
        ? l10n.chooseLocationResolvingAddress
        : (addressLabel?.trim().isNotEmpty ?? false)
        ? addressLabel!.trim()
        : l10n.locationNameUnavailable;

    return SafeArea(
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        child: Padding(
          padding: tt.cardPadding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                label,
                style: Theme.of(context).textTheme.bodyMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              SizedBox(height: tt.rowGap),
              FilledButton.icon(
                // Gate on resolution: confirming mid-lookup would silently
                // save the pin with no address (see _addressLabel == null
                // handling below), even though this bar looks settled.
                onPressed: isResolvingAddress ? null : onConfirm,
                icon: const Icon(Icons.check),
                label: Text(l10n.chooseLocationConfirm),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
