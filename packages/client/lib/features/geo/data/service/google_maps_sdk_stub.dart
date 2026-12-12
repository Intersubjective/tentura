/// Non-web platforms always have native map support when the federated map plugin runs.
bool isGoogleMapsJsReady() => true;

String resolvedGoogleMapsKey(String configured) => configured.trim();

void loadGoogleMapsSdk(String key) {}
