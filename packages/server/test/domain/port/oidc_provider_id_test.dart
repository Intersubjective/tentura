import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';

void main() {
  test('each OIDC provider has its own slug and credential type', () {
    expect(
      {
        for (final id in OidcProviderId.values)
          id: (slug: id.slug, credentialType: id.credentialType),
      },
      {
        OidcProviderId.google: (
          slug: 'google',
          credentialType: CredentialType.oidcGoogle,
        ),
        OidcProviderId.telegram: (
          slug: 'telegram',
          credentialType: CredentialType.oidcTelegram,
        ),
      },
    );
  });
}
