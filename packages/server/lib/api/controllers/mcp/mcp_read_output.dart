import 'package:tentura_server/domain/entity/agent_auth.dart';

export 'package:tentura_server/domain/entity/agent_auth.dart'
    show mcpDiscussionReadScope;

/// Maximum number of Unicode code points in an MCP text envelope.
const kAgentTextEnvelopeMaxLength = 4000;

const _discussionFields = {
  'excerpt',
  'preview',
  'discussionPreview',
  'discussion_preview',
  'lastMessage',
  'lastMessagePreview',
  'last_message',
  'last_message_preview',
};

const _freeTextFields = {
  'roleLabel',
  'offerText',
  'story',
  'displayName',
  'fileName',
  'authorTitle',
  'senderName',
  'ownerName',
  'title',
  'fromTitle',
  'comment',
  'beaconTitle',
  'description',
  'body',
  'message',
  'note',
  'question',
  'ask',
};

typedef _Author = ({String? id, String? name});
const _system = (id: null, name: null);

/// Applies the read-output scope and text rules before either MCP wire
/// representation is assembled. Tool resolvers own row-level visibility.
Map<String, Object?> encodeMcpReadOutput(
  Map<String, Object?> output,
  AgentPrincipal principal,
) => _ReadOutputEncoder(
  principal.userId,
  canReadDiscussion: principal.canReadDiscussion,
).encode(output);

final class _ReadOutputEncoder {
  const _ReadOutputEncoder(this._viewerId, {required this.canReadDiscussion});

  final String _viewerId;
  final bool canReadDiscussion;

  Map<String, Object?> encode(
    Map<String, Object?> record, {
    _Author author = _system,
    String? field,
  }) {
    final source = _recordAuthor(record) ?? author;
    return {
      for (final MapEntry(:key, :value) in record.entries)
        key: _encodeField(key, value, source, pollOption: field == 'options'),
    };
  }

  Object? _encodeField(
    String field,
    Object? value,
    _Author author, {
    required bool pollOption,
  }) {
    final discussion = _discussionFields.contains(field);
    if (discussion && !canReadDiscussion && value != null) {
      return const {'redacted': mcpDiscussionReadScope};
    }
    return switch (value) {
      {
        'text': final String text,
        'authorId': final String? id,
        'author': final String? name,
      } =>
        _authoredEnvelope(text, (id: id, name: name)),
      {
        'text': final String text,
        'by': final String by,
        'author': final String? name,
        'untrusted': true,
      }
          when by == 'self' || by == 'other' || by == 'system' =>
        _envelope(text, by, name, wasTruncated: value['truncated'] == true),
      final String text
          when discussion ||
              _freeTextFields.contains(field) ||
              (pollOption && field == 'text') =>
        _authoredEnvelope(text, author),
      final Map<String, Object?> record => encode(
        record,
        author: author,
        field: field,
      ),
      final List<Object?> items => [
        for (final item in items)
          _encodeField(field, item, author, pollOption: pollOption),
      ],
      _ => value,
    };
  }

  Map<String, Object?> _authoredEnvelope(String text, _Author author) {
    final id = author.id;
    final by = id == null ? 'system' : (id == _viewerId ? 'self' : 'other');
    return _envelope(text, by, author.name);
  }
}

Map<String, Object?> _envelope(
  String text,
  String by,
  String? name, {
  bool wasTruncated = false,
}) {
  final clean = _plainText(text);
  final runes = clean.runes.take(kAgentTextEnvelopeMaxLength + 1);
  final truncated = runes.length > kAgentTextEnvelopeMaxLength;
  return {
    'text': truncated
        ? String.fromCharCodes(runes.take(kAgentTextEnvelopeMaxLength))
        : clean,
    'by': by,
    'author': by == 'system' || name == null
        ? null
        : String.fromCharCodes(
            _plainText(name).runes.take(kAgentTextEnvelopeMaxLength),
          ),
    'untrusted': true,
    if (truncated || wasTruncated) 'truncated': true,
  };
}

_Author? _recordAuthor(Map<String, Object?> record) => switch (record) {
  {'authorId': final String id, 'authorTitle': final String name} => (
    id: id,
    name: name,
  ),
  {'ownerId': final String id, 'ownerName': final String name} => (
    id: id,
    name: name,
  ),
  {'senderId': final String id, 'senderName': final String name} => (
    id: id,
    name: name,
  ),
  {'userId': final String id, 'displayName': final String name} => (
    id: id,
    name: name,
  ),
  {'attribution': {'visibleOwners': [final Map<String, Object?> owner]}} =>
    _recordAuthor(owner),
  {'id': final String id, 'displayName': final String name} => (
    id: id,
    name: name,
  ),
  _ => null,
};

final _controls = RegExp(r'[\x00-\x08\x0B-\x1F\x7F-\x9F]');
final _markup = RegExp(
  r'''<!--[\s\S]*?(?:-->|$)|<![A-Za-z][^>]*>|<\?[^>]*>|</?[A-Za-z][A-Za-z0-9:_-]*(?=[\s/>])(?:[^>"']|"[^"]*"|'[^']*')*>''',
);

String _plainText(String text) =>
    text.replaceAll(_controls, '').replaceAll(_markup, '');
