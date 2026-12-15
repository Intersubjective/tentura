@Tags(['repo-files'])
@TestOn('vm')
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

const _widgets = 'lib/features/beacon_threads/ui/widget';
const _localizedLabel = 'beaconRoomMessageViaAssistant';

// Existing widgets in the message timestamp path. Lock down just these files,
// not unrelated room UI or the rest of the application.
const _existingWidgets = {
  'room_message_tile.dart': {
    'RoomMessageTile',
    '_FactSystemLine',
    '_CenteredTimelineBar',
    '_MessageLifecycleFooter',
    '_RoomReactionChipPill',
    '_FoldableOfferQuote',
    '_MessageBubbleInteraction',
    '_HoverActionToolbar',
    '_AuthorRoleLabel',
  },
  'room_message_text_body.dart': {'RoomMessageTextBody'},
  'room_message_trailing_meta_layout.dart': <String>{},
  'room_message_date_line.dart': {'RoomMessageEditedDateLine'},
};

// A fast, narrowly scoped guard; the full custom analyzer gate still checks
// these rules across the entire client. Empty TextStyle fallbacks, transparent
// hit targets, and token-derived spacing are allowed.
final _rawStyle = RegExp(
  r'\b(?:Color(?:\.fromARGB|\.fromRGBO)?\s*\('
  r'|Colors\.(?!transparent\b)\w+'
  r'|TextStyle\(\s*\w+\s*:'
  r'|fontSize\s*:\s*\d'
  r'|(?:EdgeInsets(?:Directional)?|BorderRadius(?:Directional)?|Radius)'
  r'\.\w+\(\s*(?:\w+\s*:\s*)?\d)',
);

void main() {
  test(
    'assistant provenance reuses the tokenized message metadata widgets',
    () async {
      final palette = await Process.run('timeout', [
        '--kill-after=2s',
        '10s',
        'python3',
        'scripts/check-design-system-palette.py',
      ], workingDirectory: '../..');
      expect(palette.exitCode, 0, reason: '${palette.stdout}${palette.stderr}');

      final labelOwners = <String>[];
      for (final file in Directory(_widgets).listSync().whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final name = file.uri.pathSegments.last;
        final source = file.readAsStringSync();
        if (_existingWidgets[name] case final existing?) {
          final unit = parseString(content: source, path: file.path).unit;
          final widgets = unit.declarations
              .whereType<ClassDeclaration>()
              .where(
                (node) =>
                    node.extendsClause?.superclass.name.lexeme.endsWith(
                      'Widget',
                    ) ??
                    false,
              )
              .map((node) => node.namePart.typeName.lexeme)
              .toSet();
          expect(
            widgets.difference(existing),
            isEmpty,
            reason: 'Reuse the timestamp widgets in $name.',
          );
          expect(
            _rawStyle.allMatches(unit.toSource()).map((match) => match[0]),
            isEmpty,
            reason: 'Use design-system tokens in $name.',
          );
        }
        if (source.contains('.$_localizedLabel')) {
          labelOwners.add(name);
        }
      }

      expect(
        labelOwners,
        isNotEmpty,
        reason: 'The metadata must read the localized assistant label.',
      );
      expect(
        labelOwners,
        everyElement(isIn(_existingWidgets.keys)),
        reason:
            'Read the label in the existing message metadata path, not a parallel renderer.',
      );
    },
  );
}
