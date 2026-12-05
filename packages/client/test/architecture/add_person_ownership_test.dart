@TestOn('vm')
@Tags(['add-person-lifecycle'])
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

const _sheet = 'lib/features/phantoms/ui/widget/phantom_create_sheet.dart';
const _case =
    'lib/features/phantoms/domain/use_case/phantom_creation_case.dart';
const _wiring = 'lib/app/di/phantom_actions.dart';

void main() {
  test('One add-person sheet and one creation case own both steps', () {
    final flowType = RegExp(
      '(?:AddPerson|PersonCreat(?:e|ion)|PhantomCreat(?:e|ion)|'
      r'CreatePerson|CreatePhantom).*?(?:Sheet|Dialog|Case)$',
      caseSensitive: false,
    );
    final relevant = RegExp(
      'AddPerson|PersonCreat|PhantomCreat|CreatePerson|CreatePhantom|'
      'personCreateName|PhantomRepositoryPort',
      caseSensitive: false,
    );
    final owners = <String>[];
    final factoryUsers = <String>[];
    for (final file in Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') ||
          file.path.contains('/_g/') ||
          RegExp(
            r'\.(?:g|gql|freezed|gr|config|schema)\.dart$',
          ).hasMatch(file.path) ||
          file.path.startsWith('lib/ui/l10n/')) {
        continue;
      }
      final source = file.readAsStringSync();
      if (RegExp(r'\bnewPhantomCreation\s*\(').hasMatch(source)) {
        factoryUsers.add(file.path);
      }
      if (!relevant.hasMatch(source)) continue;
      final unit = parseString(content: source, path: file.path).unit;
      for (final node in unit.declarations.whereType<ClassDeclaration>()) {
        final name = node.namePart.typeName.lexeme;
        final body = node.toSource();
        final ownsCreationWrites =
            body.contains('PhantomRepositoryPort') &&
            RegExp(r'\.create\s*\(').hasMatch(body) &&
            RegExp(r'\.inviteEnsure\s*\(').hasMatch(body);
        final rendersBothForms =
            body.contains('personCreateName') &&
            body.contains('personCreateInviteLabel') &&
            file.path != _sheet;
        if (flowType.hasMatch(name) || ownsCreationWrites || rendersBothForms) {
          owners.add('${file.path}:$name');
        }
      }
    }

    expect(
      owners,
      unorderedEquals([
        '$_sheet:_PhantomCreateSheet',
        '$_case:PhantomCreationCase',
      ]),
    );
    expect(factoryUsers, unorderedEquals([_sheet, _wiring]));

    final unit = parseString(content: File(_sheet).readAsStringSync()).unit;
    final legacyActions = unit.declarations.whereType<EnumDeclaration>().where(
      (enumNode) => enumNode.namePart.typeName.lexeme == '_CreateAction',
    );
    expect(
      legacyActions,
      isEmpty,
      reason: 'Create and invite are separate steps.',
    );
  });
}
