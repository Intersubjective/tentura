import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/port/oidc_provider_lookup.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';

@module
abstract class OidcProviderModule {
  @Injectable(order: 1)
  OidcProviderLookup oidcProviderLookup(OidcProviderPort provider) =>
      OidcProviderLookup([provider]);
}
