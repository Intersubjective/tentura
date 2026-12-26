import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/port/oidc_provider_lookup.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';
import 'package:tentura_server/env.dart';

import 'telegram_oidc_service.dart';

@module
abstract class OidcProviderModule {
  @Named(kTelegramOidcProvider)
  @Injectable(order: 1)
  OidcProviderPort telegramOidcProvider(Env env) => TelegramOidcService(env);

  @Injectable(order: 1)
  OidcProviderLookup oidcProviderLookup(
    OidcProviderPort google,
    @Named(kTelegramOidcProvider) OidcProviderPort telegram,
  ) => OidcProviderLookup([google, telegram]);
}
