@Tags(['repo-files'])
@TestOn('vm')
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

const _peoplePath = 'lib/features/friends/ui/screen/friends_screen.dart';
const _fieldPath =
    'lib/features/constellation/ui/widget/constellation_create_entry.dart';
const _sheetPath = 'lib/features/phantoms/ui/widget/phantom_create_sheet.dart';
const _diPath = 'lib/app/di/phantom_actions.dart';
const _casePath =
    'lib/features/phantoms/domain/use_case/phantom_creation_case.dart';
const _invitePath = 'lib/features/invitation/ui/bloc/invitation_cubit.dart';

void main() {
  test('the standard QA browser run needs no dedicated placeholder override', () {
    final overrides = <String>[];
    for (final path in [
      '../../scripts/run_client_integration_web_local.sh',
      'lib/features/constellation/domain/use_case/constellation_field_store_case.dart',
    ]) {
      if (File(path).readAsStringSync().contains('QA_PHANTOMS_ENABLED')) {
        overrides.add(path);
      }
    }
    expect(overrides, isEmpty);
  });

  test('placeholder widgets use application actions for reads and writes', () {
    final forbidden = RegExp(
      r'GetIt\.(?:I|instance)\s*(?:\.\w+\s*)?<\s*'
      r'(?:\w*Repository(?:Port)?|ConstellationFieldStoreCase)\s*>'
      r'|\bPhantomCreationCase\s*\(',
    );
    final violations = <String>[];
    final paths = <String>{
      _peoplePath,
      'lib/features/friends/ui/widget/people_without_accounts.dart',
      _fieldPath,
      'lib/features/constellation/ui/widget/constellation_link_notices.dart',
      'lib/features/phantoms/ui/widget/phantom_context_panel.dart',
      _sheetPath,
      'lib/features/phantoms/ui/widget/phantom_field_builder.dart',
      'lib/features/phantoms/ui/widget/phantom_invite_presentation.dart',
      for (final file in _placeholderUi())
        if (file.readAsStringSync().contains('newPhantomCreation')) file.path,
    };
    for (final path in paths) {
      final lines = File(path).readAsLinesSync();
      for (final (index, line) in lines.indexed) {
        if (forbidden.hasMatch(line)) {
          violations.add('$path:${index + 1} ${line.trim()}');
        }
      }
    }
    expect(violations, isEmpty);
  });

  test('People and the Field share the existing DI-backed person sheet', () {
    final factoryBodies = _nodes(_parse(_diPath)).callables
        .where((function) => function.$1 == 'newPhantomCreation')
        .map((function) => _tokens(function.$2));
    expect(factoryBodies, contains(contains('PhantomCreationCase')));
    expect(_duplicateCreationImplementations(), isEmpty);

    final people = _nodes(_parse(_peoplePath));
    final field = _nodes(_parse(_fieldPath));
    final ui = [
      for (final file in _dartSources('lib/features/phantoms/ui'))
        _nodes(_parse(file.path)),
    ];
    final functions = [for (final unit in ui) ...unit.callables];
    final sharedCalls = people.calls
        .map((call) => call.methodName.name)
        .toSet()
        .intersection(field.calls.map((call) => call.methodName.name).toSet());
    final openers = [
      for (final (name, body) in functions)
        if (!name.startsWith('_'))
          if (_reachableTokens(body, functions).containsAll({
            'newPhantomCreation',
            '_PhantomCreateSheet',
          }))
            name,
    ];
    expect(
      openers,
      hasLength(1),
      reason: 'People and Field call one shared sheet opener',
    );
    expect(
      functions.map((function) => function.$1),
      isNot(contains('showPhantomCreateSheet')),
    );
    expect(sharedCalls, contains(openers.single));
  });

  test('People refreshes through the opened form saved callback', () {
    final people = _nodes(_parse(_peoplePath));
    final saves = people.namedArguments.where(
      (argument) => argument.name.lexeme == 'onSaved',
    );
    expect(
      saves,
      hasLength(1),
      reason: 'People supplies its own saved callback',
    );
    final callback = _reachableTokens(
      saves.single.argumentExpression,
      people.callables,
    );
    expect(callback, containsAll(['PhantomFieldAccess', 'enabled', 'refresh']));

    final sheet = _nodes(_parse(_sheetPath));
    expect(
      sheet.namedArguments
          .where((arg) => arg.name.lexeme == 'onSaved')
          .map((arg) => _tokens(arg.argumentExpression)),
      contains(contains('onSaved')),
      reason: 'The shared opener forwards the callback to the existing sheet',
    );
    final saveHandlers = [
      for (final (_, body) in sheet.callables)
        if (_nodes(body).calls.any(
          (call) =>
              call.methodName.name == 'save' &&
              call.target != null &&
              _tokens(call.target!).contains('create'),
        ))
          body,
    ];
    expect(saveHandlers, hasLength(1));
    expect(
      _nodes(saveHandlers.single).calls.where(
        (call) =>
            call.target != null && _tokens(call.target!).contains('onSaved'),
      ),
      hasLength(1),
      reason: 'The creation handler calls the saved callback once',
    );
  });

  test(
    'the People add-person form hands off to the contact import preview',
    () {
      final nodes = _nodes(_parse(_peoplePath));
      final imports = nodes.namedArguments.where(
        (argument) => argument.name.lexeme == 'onImportContacts',
      );
      expect(
        imports,
        hasLength(1),
        reason: 'People supplies the import callback',
      );
      expect(
        _reachableTokens(imports.single.argumentExpression, nodes.callables),
        contains('showContactImportSheet'),
      );
      expect(
        nodes.calls
            .where((call) => call.methodName.name == 'showContactImportSheet')
            .map(
              (call) => call.argumentList.arguments
                  .whereType<NamedArgument>()
                  .map((argument) => argument.name.lexeme),
            ),
        contains(containsAll(['activePersonIds', 'namesOnMap'])),
        reason:
            'The import widget test checks the actual values in both arguments',
      );
    },
  );

  test('People entry points have no direct invitation creation path', () {
    final people = _parse(_peoplePath);
    final nodes = _nodes(people);
    expect(
      [
        ..._tokens(people).intersection({
          '_onCreateInvitation',
          '_emphasizedInvitationId',
          'createInvitation',
        }),
        for (final call in nodes.calls)
          if (const {'jumpTo', 'animateTo'}.contains(call.methodName.name) &&
              call.target != null &&
              _tokens(call.target!).contains('_invitesScrollController'))
            call.toSource(),
      ],
      isEmpty,
      reason:
          'People cannot call the invitation Cubit, including an early return',
    );
    expect(
      _nodes(_parse(_invitePath)).callables.map((function) => function.$1),
      contains('createInvitation'),
      reason: 'The invitation Cubit still serves request invitations',
    );
  });
}

Iterable<File> _placeholderUi() => _dartSources('lib/features/phantoms/ui');

Iterable<File> _dartSources(String path) => Directory(path)
    .listSync(recursive: true)
    .whereType<File>()
    .where(
      (file) =>
          file.path.endsWith('.dart') &&
          !RegExp(
            r'\.(g|gql|gr|config|freezed|schema)\.dart$',
          ).hasMatch(file.path),
    );

CompilationUnit _parse(String path, [String? source]) => parseString(
  path: path,
  content: source ?? File(path).readAsStringSync(),
).unit;

Set<String> _tokens(AstNode node) {
  final tokens = <String>{};
  for (
    Token? token = node.beginToken;
    token != null && token.offset < node.end && !token.isEof;
    token = token.next
  ) {
    tokens.add(token.lexeme);
  }
  return tokens;
}

Set<String> _reachableTokens(AstNode root, List<(String, AstNode)> callables) {
  final tokens = _tokens(root);
  final visited = <AstNode>{root};
  var foundHelper = true;
  while (foundHelper) {
    foundHelper = false;
    for (final (name, body) in callables) {
      if (tokens.contains(name) && visited.add(body)) {
        tokens.addAll(_tokens(body));
        foundHelper = true;
      }
    }
  }
  return tokens;
}

Iterable<String> _duplicateCreationImplementations() sync* {
  const relevantTokens = {
    'PhantomCreationCase',
    'PhantomRepositoryPort',
    'personCreateTitle',
    'personCreateAddToMap',
  };
  for (final file in _dartSources('lib')) {
    if (file.path.startsWith('lib/ui/l10n/')) continue;
    final source = file.readAsStringSync();
    if (!relevantTokens.any(source.contains)) continue;
    final unit = _parse(file.path, source);
    for (final declaration in unit.declarations.whereType<ClassDeclaration>()) {
      final name = declaration.namePart.typeName.lexeme;
      final base = declaration.extendsClause?.superclass.name.lexeme;
      final tokens = _tokens(declaration);
      final rendersCreationForm = tokens.containsAll({
        'personCreateTitle',
        'personCreateAddToMap',
      });
      final savesFromWidget =
          tokens.contains('PhantomCreationCase') &&
          _nodes(declaration).calls.any(
            (call) =>
                call.methodName.name == 'save' &&
                call.argumentList.arguments.whereType<NamedArgument>().any(
                  (argument) => argument.name.lexeme == 'position',
                ),
          );
      if (const {'State', 'StatefulWidget', 'StatelessWidget'}.contains(base) &&
          (rendersCreationForm || savesFromWidget) &&
          !(file.path == _sheetPath &&
              const {
                '_PhantomCreateSheet',
                '_PhantomCreateSheetState',
              }.contains(name))) {
        yield '${file.path}:$name implements another person creation form';
      }

      if (file.path.contains('/domain/') &&
          tokens.contains('PhantomRepositoryPort') &&
          _nodes(declaration).calls.any(_createsNamedPerson) &&
          !(file.path == _casePath && name == 'PhantomCreationCase')) {
        yield '${file.path}:$name implements another person creation case';
      }
    }
  }
}

bool _createsNamedPerson(MethodInvocation call) =>
    call.methodName.name == 'create' &&
    call.argumentList.arguments.whereType<NamedArgument>().any(
      (argument) => argument.name.lexeme == 'name',
    );

_Nodes _nodes(AstNode node) => _Nodes()..visit(node);

class _Nodes extends RecursiveAstVisitor<void> {
  final calls = <MethodInvocation>[];
  final namedArguments = <NamedArgument>[];
  final callables = <(String, AstNode)>[];

  void visit(AstNode node) => node.accept(this);

  @override
  void visitMethodInvocation(MethodInvocation node) {
    calls.add(node);
    super.visitMethodInvocation(node);
  }

  @override
  void visitNamedArgument(NamedArgument node) {
    namedArguments.add(node);
    super.visitNamedArgument(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    callables.add((node.name.lexeme, node.functionExpression.body));
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    callables.add((node.name.lexeme, node.body));
    super.visitMethodDeclaration(node);
  }
}
