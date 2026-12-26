import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:test/test.dart';

const _port = 'lib/domain/port/oidc_provider_port.dart';
const _googleService = 'lib/data/service/oidc/google_oidc_service.dart';

/// Code only: comments and string contents (import URIs too) are not symbols.
List<String> _symbols(CompilationUnit unit) {
  final symbols = <String>[];
  for (
    var token = unit.beginToken;
    token.type != TokenType.EOF;
    token = token.next!
  ) {
    if (token.type != TokenType.STRING) symbols.add(token.lexeme);
  }
  return symbols;
}

CompilationUnit _parse(String path) =>
    parseString(content: File(path).readAsStringSync()).unit;

void main() {
  test('the OIDC provider port names no single provider', () {
    final symbols = _symbols(_parse(_port));

    expect(symbols, contains('OidcProviderPort'));
    expect(
      symbols.where((symbol) => symbol.toLowerCase().contains('google')),
      isEmpty,
    );
  });

  test('the Google service has no JWKS or signature code of its own', () {
    final unit = _parse(_googleService);
    final symbols = _symbols(unit);

    expect(symbols, contains('GoogleOidcService'));
    expect(
      symbols.toSet().intersection({
        'JWTKey',
        'fromJWK',
        '_jwksCache',
        '_fetchJwks',
      }),
      isEmpty,
      reason: 'key loading and caching belong to the shared verifier',
    );
    expect(
      symbols.join(' '),
      isNot(contains('JWT . verify')),
      reason: 'signature checks belong to the shared verifier',
    );
    expect(
      unit.directives
          .whereType<ImportDirective>()
          .map((directive) => directive.uri.stringValue!)
          .where(
            (uri) =>
                uri.startsWith('package:dart_jsonwebtoken/') ||
                uri.startsWith('package:pointycastle/'),
          ),
      isEmpty,
      reason: 'the Google service needs no JWT or crypto library',
    );
  });
}
