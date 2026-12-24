import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// The SDK can publish its namespace before the map constructor is ready.
bool isGoogleMapsJsReady() {
  final google = globalContext.getProperty<JSObject?>('google'.toJS);
  final maps = google?.getProperty<JSObject?>('maps'.toJS);
  return maps?.has('Map') ?? false;
}

@JS('tenturaGoogleMapsApiKey')
external JSString? get _deployedKey;

String resolvedGoogleMapsKey(String configured) {
  final key = configured.trim();
  return key.isEmpty ? (_deployedKey?.toDart ?? '').trim() : key;
}

void loadGoogleMapsSdk(String key) {
  const id = 'tentura-google-maps-sdk';
  if (key.isEmpty || web.document.getElementById(id) != null) {
    return;
  }
  final url = Uri.https('maps.googleapis.com', '/maps/api/js', {
    'key': key,
    'loading': 'async',
  });
  final script = web.HTMLScriptElement()
    ..id = id
    ..async = true
    ..src = url.toString();
  web.document.head?.appendChild(script);
}
