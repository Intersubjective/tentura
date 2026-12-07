import 'package:tentura/ui/l10n/l10n.dart';

/// Canonical pre-Flutter web shell strings (#1487).
///
/// The same values are embedded in `web/index.html` for the bundle-download
/// phase; `test/web/web_bootstrap_splash_contract_test.dart` keeps them aligned.
String webBootstrapLoadingStatus(L10n l10n) => l10n.webBootstrapLoadingStatus;

String webBootstrapSlowConnectionHint(L10n l10n) =>
    l10n.webBootstrapSlowConnectionHint;
