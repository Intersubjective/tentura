import 'package:tentura_server/domain/entity/oidc_provider_id.dart';

import 'oidc_provider_port.dart';

/// DI name of the Telegram [OidcProviderPort]; the unnamed one is Google.
const kTelegramOidcProvider = 'telegram';

/// The registered OIDC providers by their [OidcProviderPort.id].
class OidcProviderLookup {
  OidcProviderLookup(Iterable<OidcProviderPort> providers)
    : _providers = {for (final provider in providers) provider.id: provider};

  final Map<OidcProviderId, OidcProviderPort> _providers;

  /// The provider with [id], or null when it is not registered.
  OidcProviderPort? byId(OidcProviderId id) => _providers[id];

  /// The providers this server has settings for, in registration order.
  Iterable<OidcProviderPort> get configured =>
      _providers.values.where((provider) => provider.isConfigured);
}
