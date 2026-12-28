@Tags(['repo-files'])
library;

import 'package:test/test.dart';

import '../../../support/client_schema.dart';

void main() {
  final sdl = readClientSchema();
  for (final type in ['beacon', 'v2_Beacon', 'v2_BeaconHierarchySummary']) {
    test('$type exposes independent nullable hero choices', () {
      final fields = committedFields(sdl, type);
      for (final name
          in type == 'beacon'
              ? ['hero_icon_id', 'hero_color_id']
              : ['heroIconId', 'heroColorId']) {
        expect(fields[name]?.type, 'String', reason: '$type.$name');
      }
    });
  }
  for (final operation in [
    'beaconCreate',
    'beaconUpdate',
    'beaconUpdateDraft',
    'beaconChildCreate',
    'beaconBudFromPost',
    'postUpdateDraft',
  ]) {
    test('$operation accepts nullable hero IDs in the client schema', () {
      final field = committedFields(sdl, 'mutation_root')[operation]!;
      expect(field.args, containsPair('heroIconId', 'String'));
      expect(field.args, containsPair('heroColorId', 'String'));
    });
  }
}
