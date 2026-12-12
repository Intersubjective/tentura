import 'package:test/test.dart';

import 'mcp_read_output_fixture.dart';

const _title = {
  'text': 'Moving day',
  'by': 'other',
  'author': 'Anna K.',
  'untrusted': true,
};

const _discussionText = {
  'excerpt': 'Could you bring a van?',
  'preview': 'I can help',
  'lastMessage': 'See you at nine',
};

Map<String, Object?> _fixture(String field) => {
  'attention': {
    'id': 'Bmoving',
    'title': _title,
    field: authoredText(_discussionText[field]!),
  },
};

void main() {
  for (final (name, field) in [
    ('attention message excerpt', 'excerpt'),
    ('discussion preview', 'preview'),
    ('last message line', 'lastMessage'),
  ]) {
    test('redacts the $name without discussions.read', () async {
      final result = await callReadFixture(
        _fixture(field),
        effectiveScopes: const ['tentura.read', 'discussions.write'],
      );
      expect(result, {
        'attention': {
          'id': 'Bmoving',
          'title': _title,
          field: {'redacted': 'discussions.read'},
        },
      });
    });

    test('returns an envelope for the $name with discussions.read', () async {
      final result = await callReadFixture(_fixture(field));
      expect(result, {
        'attention': {
          'id': 'Bmoving',
          'title': _title,
          field: {
            'text': _discussionText[field],
            'by': 'other',
            'author': 'Anna K.',
            'untrusted': true,
          },
        },
      });
    });
  }
}
