import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/port/oidc_provider_lookup.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';

final class _FakeProvider implements OidcProviderPort {
  const _FakeProvider(this.id);

  @override
  final OidcProviderId id;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  const google = _FakeProvider(OidcProviderId.google);
  const telegram = _FakeProvider(OidcProviderId.telegram);

  test('each provider is found by its own id', () {
    for (final providers in [
      [google, telegram],
      [telegram, google],
    ]) {
      final lookup = OidcProviderLookup(providers);
      expect(lookup.byId(OidcProviderId.google), same(google));
      expect(lookup.byId(OidcProviderId.telegram), same(telegram));
    }
  });

  test('a missing provider is never replaced by another one', () {
    final lookup = OidcProviderLookup(const [google]);
    expect(lookup.byId(OidcProviderId.google), same(google));

    // Reporting the gap with null or with an exception are both fine.
    OidcProviderPort? found;
    try {
      found = lookup.byId(OidcProviderId.telegram);
    } on Object catch (_) {}
    expect(found, isNull);
  });
}
