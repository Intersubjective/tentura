import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/mcp/mcp_read_output.dart';

import 'mcp_read_output_fixture.dart';

void main() {
  for (final (by, id, name) in [
    ('self', fixtureViewer, 'Sam R.'),
    ('other', fixtureOtherAuthor, 'Anna K.'),
    ('system', null, null),
  ]) {
    test(
      'marks $by text as untrusted with its author and no extra keys',
      () async {
        final result = await callReadFixture({
          'message': authoredText('Hi', authorId: id, author: name),
        });
        expect(result['message'], {
          'text': 'Hi',
          'by': by,
          'author': name,
          'untrusted': true,
        });
      },
    );
  }

  test('strips Unicode controls and preserves line breaks and tabs', () async {
    final result = await callReadFixture({
      'messages': [
        authoredText('a\nb\tc'),
        authoredText('a\u0000b\u0007c\u001Bd\u007F'),
        authoredText('a\u0085b\u009Fc'),
      ],
    });
    expect(result['messages'], [
      containsPair('text', 'a\nb\tc'),
      containsPair('text', 'abcd'),
      containsPair('text', 'abc'),
    ]);
  });

  test('removes HTML tags and preserves ordinary less-than signs', () async {
    final result = await callReadFixture({
      'messages': [
        authoredText('<b>Hi</b> there<script>x</script>'),
        authoredText('1 < 2'),
        authoredText('<3'),
      ],
    });
    expect(result['messages'], [
      containsPair('text', allOf(contains('Hi there'), isNot(contains('<')))),
      containsPair('text', '1 < 2'),
      containsPair('text', '<3'),
    ]);
  });

  test('marks overlong text when it clips the output', () async {
    final probe = 'x' * (256 * 1024);
    final output = await callReadFixture({'message': authoredText(probe)});
    final envelope = output['message']! as Map<String, Object?>;
    expect(envelope['truncated'], isTrue);
    final clipped = envelope['text']! as String;
    expect(clipped.length, allOf(greaterThan(0), lessThan(probe.length)));
    expect(clipped, probe.substring(0, clipped.length));
  });

  test(
    'keeps text at the limit and clips text one character over it',
    () async {
      final exact = 'x' * kAgentTextEnvelopeMaxLength;
      final result = await callReadFixture({
        'messages': [authoredText(exact), authoredText('${exact}y')],
      });
      expect(result['messages'], [
        allOf(containsPair('text', exact), isNot(contains('truncated'))),
        allOf(containsPair('text', exact), containsPair('truncated', true)),
      ]);
    },
  );

  test(
    'envelopes nested Request, message and poll text without changing metadata',
    () async {
      final result = await callReadFixture({
        'items': [
          {
            'id': 'Bmoving',
            'request': {
              'title': authoredText('Moving day'),
              'description': authoredText('Need a van'),
              'createdAt': '2026-01-02T03:04:05Z',
            },
            'messages': [
              {'id': 'Mfirst', 'body': authoredText('I can help')},
            ],
            'poll': {
              'question': authoredText('Which day?'),
              'options': [
                {'text': authoredText('Monday'), 'votes': 2, 'selected': true},
              ],
            },
          },
        ],
      });
      expect(result, {
        'items': [
          {
            'id': 'Bmoving',
            'request': {
              'title': _untrusted('Moving day'),
              'description': _untrusted('Need a van'),
              'createdAt': '2026-01-02T03:04:05Z',
            },
            'messages': [
              {'id': 'Mfirst', 'body': _untrusted('I can help')},
            ],
            'poll': {
              'question': _untrusted('Which day?'),
              'options': [
                {'text': _untrusted('Monday'), 'votes': 2, 'selected': true},
              ],
            },
          },
        ],
      });
    },
  );

  for (final (kind, path, text) in <(String, List<Object>, String)>[
    ('person name', ['people', 0, 'displayName'], 'Anna K.'),
    ('Request title', ['request', 'title'], 'Moving day'),
    ('Request description', ['request', 'description'], 'Need a van'),
    ('message', ['discussion', 'messages', 0, 'body'], 'See you there'),
    ('Question', ['questions', 'messages', 0, 'body'], 'What time?'),
    ('offer message', ['request', 'offers', 0, 'message'], 'I can help'),
    (
      'forward note',
      ['request', 'forwards', 0, 'note'],
      'This may interest you',
    ),
    (
      'poll question',
      ['discussion', 'messages', 1, 'poll', 'question'],
      'Which day?',
    ),
    (
      'poll option',
      ['discussion', 'messages', 1, 'poll', 'options', 0, 'text'],
      'Monday',
    ),
    (
      'baton ask',
      ['discussion', 'messages', 2, 'baton', 'ask'],
      'Please bring boxes',
    ),
    (
      'shared phantom name',
      ['field', 'sharedPhantoms', 0, 'displayName'],
      'Van contact',
    ),
    ('own note', ['people', 0, 'privateDetails', 'note'], 'Call tomorrow'),
  ]) {
    test('envelopes $kind in its read summary', () async {
      final result = await callReadFixture(_readSummary);
      final mine = path.contains('privateDetails');
      expect(
        _readField(result, path),
        {
          'text': text,
          'by': mine ? 'self' : 'other',
          'author': mine ? 'Sam R.' : 'Anna K.',
          'untrusted': true,
        },
        reason: path.join('.'),
      );
    });
  }
}

// The read tool returns text in the source field, with attribution on the
// enclosing records. None of these leaves comes pre-tagged as free text.
const _readSummary = <String, Object?>{
  'people': [
    {
      'id': fixtureOtherAuthor,
      'displayName': 'Anna K.',
      'privateDetails': {
        'ownerId': fixtureViewer,
        'ownerName': 'Sam R.',
        'note': 'Call tomorrow',
      },
    },
  ],
  'request': {
    'id': 'Bmoving',
    'authorId': fixtureOtherAuthor,
    'authorTitle': 'Anna K.',
    'title': 'Moving day',
    'description': 'Need a van',
    'offers': [
      {
        'userId': fixtureOtherAuthor,
        'displayName': 'Anna K.',
        'message': 'I can help',
        'kind': 'regular',
      },
    ],
    'forwards': [
      {
        'senderId': fixtureOtherAuthor,
        'senderName': 'Anna K.',
        'recipientId': fixtureViewer,
        'note': 'This may interest you',
      },
    ],
  },
  'discussion': {
    'messages': [
      {
        'id': 'Mreply',
        'authorId': fixtureOtherAuthor,
        'authorTitle': 'Anna K.',
        'body': 'See you there',
      },
      {
        'id': 'Mpoll',
        'authorId': fixtureOtherAuthor,
        'authorTitle': 'Anna K.',
        'poll': {
          'id': 'Pmoving',
          'question': 'Which day?',
          'options': [
            {'id': 'Vmonday', 'text': 'Monday', 'votes': 2},
          ],
        },
      },
      {
        'id': 'Mask',
        'authorId': fixtureOtherAuthor,
        'authorTitle': 'Anna K.',
        'baton': {
          'id': 'Lboxes',
          'ask': 'Please bring boxes',
          'status': 'open',
        },
      },
    ],
  },
  'questions': {
    'messages': [
      {
        'id': 'Mquestion',
        'authorId': fixtureOtherAuthor,
        'authorTitle': 'Anna K.',
        'body': 'What time?',
      },
    ],
  },
  'field': {
    'sharedPhantoms': [
      {
        'id': 'Fvan',
        'displayName': 'Van contact',
        'attribution': {
          'visibleOwners': [
            {'id': fixtureOtherAuthor, 'displayName': 'Anna K.'},
          ],
        },
      },
    ],
  },
};

Object? _readField(Map<String, Object?> output, List<Object> path) {
  Object? value = output;
  for (final step in path) {
    value = switch ((value, step)) {
      (final Map<String, Object?> fields, final String key) => fields[key],
      (final List<Object?> items, final int index) when index < items.length =>
        items[index],
      _ => null,
    };
  }
  return value;
}

Matcher _untrusted(String text) =>
    allOf(containsPair('text', text), containsPair('untrusted', true));
