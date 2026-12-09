import 'dart:io';

import 'package:test/test.dart';

const _credentialCase = 'lib/domain/use_case/credential_case.dart';
const _sessionPort = 'lib/domain/port/session_repository_port.dart';
// Keep this test out of repository-wide searches for the removed identifier.
const _credentialRevocationMethod =
    'revokeBy'
    'CredentialId';

String _docCommentBefore(String source, RegExp declaration) {
  final match = declaration.firstMatch(source)!;
  return source
      .substring(0, match.start)
      .trimRight()
      .split('\n')
      .reversed
      .map((line) => line.trimLeft())
      .takeWhile((line) => line.startsWith('///'))
      .toList()
      .reversed
      .map((line) => line.substring(3).trim())
      .join(' ');
}

void main() {
  test('credential management documents transactional session revocation', () {
    final source = File(_credentialCase).readAsStringSync();
    expect(source, isNot(contains('does **not** yet revoke')));
    expect(source, isNot(contains('immediate revocation is owed')));
    final doc = _docCommentBefore(
      source,
      RegExp(
        r'^(?:@[^\n]*\n)*(?:final )?class CredentialCase\b',
        multiLine: true,
      ),
    );
    expect(doc, contains('UserRepositoryPort.removeCredential'));
    expect(doc, matches(RegExp(r'\brevok\w*\b')));
    expect(doc, matches(RegExp(r'\bsessions?\b')));
    expect(doc, contains('transaction'));
    // Review the order described in the comment without prescribing phrasing.
    expect(doc, matches(RegExp(r'\bdelet\w*\b')));
  });

  test(
    'credential management has no separate session revocation dependency',
    () {
      final code = File(_credentialCase)
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      expect(
        code,
        isNot(
          matches(
            RegExp(
              r'SessionRepositoryPort|session_repository_port|\brevok\w*',
            ),
          ),
        ),
      );
    },
  );

  test(
    'the session port removes unused credential revocation or documents its retention',
    () {
      final source = File(_sessionPort).readAsStringSync();
      final declaration = RegExp(
        '^ *Future<void> $_credentialRevocationMethod\\(',
        multiLine: true,
      );
      if (!declaration.hasMatch(source)) {
        final references = [
          for (final root in ['lib', 'test'])
            for (final file in Directory(root).listSync(recursive: true))
              if (file is File &&
                  file.path.endsWith('.dart') &&
                  !file.path.endsWith('.mocks.dart') &&
                  !file.path.endsWith('.g.dart') &&
                  !file.path.endsWith('.freezed.dart') &&
                  !file.path.endsWith('.gr.dart') &&
                  !file.path.endsWith('.config.dart') &&
                  !file.path.endsWith('.schema.dart') &&
                  file.readAsStringSync().contains(_credentialRevocationMethod))
                file.path,
        ];
        expect(references, isEmpty);
        return;
      }
      final doc = _docCommentBefore(source, declaration);
      // The reason itself is reviewed in prose, with no required wording.
      // A purpose-only description or bare status supplies no rationale.
      final rationale = doc
          .replaceFirst(
            'Revoke every active session tied to [credentialId].',
            '',
          )
          .replaceFirst(
            'Called transactionally when its credential is removed, '
                'before the `ON DELETE SET NULL` FK fires.',
            '',
          )
          .trim();
      expect(
        rationale,
        isNot(
          matches(
            RegExp(
              r'^(?:foo|deprecated|unused|no callers)?[.!]?$',
              caseSensitive: false,
            ),
          ),
        ),
        reason: 'Give a reason for keeping the unused port method.',
      );
    },
  );
}
