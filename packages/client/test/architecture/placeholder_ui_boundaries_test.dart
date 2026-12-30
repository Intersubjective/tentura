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

    final flow = _PeopleLaunchBoundary();
    final field = _nodes(_parse(_fieldPath));
    final openers = [
      for (final (name, body) in flow.dependencies)
        if (!name.startsWith('_') &&
            _tokens(
              body,
            ).containsAll({'newPhantomCreation', '_PhantomCreateSheet'}))
          name,
    ];
    expect(openers, [
      'showAddPerson',
    ], reason: 'One function owns opening the creation sheet');
    expect(
      flow.dependencies.map((function) => function.$1),
      isNot(contains('showPhantomCreateSheet')),
    );
    expect(
      field.calls.map((call) => call.methodName.name),
      contains(openers.single),
    );
    expect(
      flow.launchers,
      hasLength(1),
      reason: 'People uses a single reusable non-map entry to that same sheet',
    );
  });

  test(
    'People refreshes through the shared launcher and sheet saved callback',
    () {
      final flow = _PeopleLaunchBoundary();
      expect(flow.launchers, hasLength(1));
      final launcher = flow.launchers.single;
      expect(
        _reachableTokens(launcher, flow.dependencies),
        containsAll(['PhantomFieldAccess', 'enabled']),
        reason: 'The launcher uses the existing Field facade',
      );
      final saves = [
        for (final body in _reachableBodies(launcher, flow.dependencies))
          for (final argument in _nodes(body).namedArguments)
            if (argument.name.lexeme == 'onSaved') argument.argumentExpression,
      ];
      expect(
        saves.map(
          (body) => _reachableTokens(body, [
            ...flow.dependencies,
            ...flow.people.callables,
          ]),
        ),
        contains(contains('refresh')),
        reason: 'The non-map opener hands the Field refresh to the saved sheet',
      );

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
    },
  );

  test(
    'People delegates the add-person import hand-off to the shared launcher',
    () {
      final flow = _PeopleLaunchBoundary();
      expect(
        flow.people.calls.map((call) => call.methodName.name),
        isNot(contains('showContactImportSheet')),
        reason: 'FriendsScreen no longer owns contact-import wiring',
      );
      expect(flow.launchers, hasLength(1));
      final calls = [
        for (final body in _reachableBodies(
          flow.launchers.single,
          flow.dependencies,
        ))
          ..._nodes(body).calls,
      ];
      expect(
        calls
            .where((call) => call.methodName.name == 'showContactImportSheet')
            .map(
              (call) => call.argumentList.arguments
                  .whereType<NamedArgument>()
                  .map((arg) => arg.name.lexeme),
            ),
        contains(containsAll(['activePersonIds', 'namesOnMap'])),
        reason:
            'The shared launcher hands the contact preview its capacity and matching inputs',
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

/// Follow the People entry into another source unit; no launcher name or
/// file is prescribed. Existing widget tests exercise the actual callbacks.
class _PeopleLaunchBoundary {
  final people = _nodes(_parse(_peoplePath));
  late final dependencies = [
    for (final file in _dartSources('lib'))
      if (file.path != _peoplePath &&
          (file.path.contains('/ui/') || file.path.startsWith('lib/app/di/')))
        if (file.readAsStringSync() case final source
            when source.contains('showAddPerson') ||
                source.contains('showContactImportSheet') ||
                source.contains('PhantomFieldAccess'))
          ..._nodes(_parse(file.path, source)).callables,
  ];

  late final launchers = [
    for (final (name, body) in dependencies)
      if (!name.startsWith('_') &&
          people.calls.any((call) => call.methodName.name == name) &&
          _reachableTokens(
            body,
            dependencies,
          ).contains('showContactImportSheet') &&
          (name == 'showAddPerson' ||
              _reachableTokens(body, dependencies).contains('showAddPerson')))
        body,
  ];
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

Iterable<AstNode> _reachableBodies(
  AstNode root,
  List<(String, AstNode)> callables,
) sync* {
  final pending = [root];
  final visited = <AstNode>{};
  while (pending.isNotEmpty) {
    final body = pending.removeLast();
    if (!visited.add(body)) continue;
    yield body;
    final tokens = _tokens(body);
    pending.addAll([
      for (final (name, candidate) in callables)
        if (tokens.contains(name) && !visited.contains(candidate)) candidate,
    ]);
  }
}

Set<String> _reachableTokens(AstNode root, List<(String, AstNode)> callables) =>
    {
      for (final body in _reachableBodies(root, callables)) ..._tokens(body),
    };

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
