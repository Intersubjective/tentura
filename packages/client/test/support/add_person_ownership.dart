import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

const _sheet = 'lib/features/phantoms/ui/widget/phantom_create_sheet.dart';
const _case =
    'lib/features/phantoms/domain/use_case/phantom_creation_case.dart';
const _wiring = 'lib/app/di/phantom_actions.dart';
const _phantomUi = 'lib/features/phantoms/ui/';
const _existingAvatarWidgets = {
  '${_phantomUi}widget/private_person_avatar.dart:PrivatePersonAvatar',
  '${_phantomUi}widget/private_person_avatar.dart:_PrivatePhoto',
  '${_phantomUi}widget/private_avatar_actions.dart:PrivateAvatarActions',
};

void expectAddPersonOwnership() {
  final flowType = RegExp(
    '(?:AddPerson|PersonCreat(?:e|ion)|PhantomCreat(?:e|ion)|'
    r'CreatePerson|CreatePhantom).*?(?:Sheet|Dialog|Case)$',
    caseSensitive: false,
  );
  final relevant = RegExp(
    'AddPerson|PersonCreat|PhantomCreat|CreatePerson|CreatePhantom|'
    'DraftPerson|DraftPhantom|personCreateName|PhantomRepositoryPort',
    caseSensitive: false,
  );
  final avatarName = RegExp(
    'avatar|portrait|privatephoto',
    caseSensitive: false,
  );
  final owners = <String>[];
  final newAvatarWidgets = <String>[];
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
    final isPhantomUi = file.path.startsWith(_phantomUi);
    if (!isPhantomUi && !relevant.hasMatch(source)) continue;
    final unit = parseString(content: source, path: file.path).unit;
    for (final node in unit.declarations.whereType<ClassDeclaration>()) {
      final name = node.namePart.typeName.lexeme;
      final body = node.toSource();
      final ownsCreationWrites =
          body.contains('PhantomRepositoryPort') &&
          RegExp(r'\.create\s*\(').hasMatch(body) &&
          (file.path.startsWith('lib/features/phantoms/domain/') ||
              RegExp(r'\.inviteEnsure\s*\(').hasMatch(body));
      final rendersBothForms =
          body.contains('personCreateName') &&
          body.contains('personCreateInviteLabel') &&
          file.path != _sheet;
      final declaration = '${file.path}:$name';
      if (flowType.hasMatch(name) || ownsCreationWrites || rendersBothForms) {
        owners.add(declaration);
      }
      final isWidget = const [
        'Widget',
        'StatefulWidget',
        'StatelessWidget',
      ].contains(node.extendsClause?.superclass.toSource());
      final rendersAvatar =
          (body.contains('Image.memory(') &&
              (body.contains('ClipOval(') || body.contains('CircleAvatar('))) ||
          (body.contains('pickPhantomImage(') &&
              body.contains('showSingleEmojiPicker('));
      if (isWidget &&
          (isPhantomUi || relevant.hasMatch(name)) &&
          (avatarName.hasMatch(name) || rendersAvatar) &&
          !_existingAvatarWidgets.contains(declaration)) {
        newAvatarWidgets.add(declaration);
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
  expect(
    newAvatarWidgets,
    isEmpty,
    reason: 'Reuse the existing avatar widgets.',
  );

  final unit = parseString(content: File(_sheet).readAsStringSync()).unit;
  final legacyActions = unit.declarations.whereType<EnumDeclaration>().where(
    (enumNode) => enumNode.namePart.typeName.lexeme == '_CreateAction',
  );
  expect(
    legacyActions,
    isEmpty,
    reason: 'Create and invite are separate steps.',
  );
}
