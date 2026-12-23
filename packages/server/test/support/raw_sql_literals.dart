import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// One Drift `custom*` call and what could be read from it without running it.
final class RawSqlCall {
  const RawSqlCall({
    required this.location,
    this.sql,
    this.parameterTypes = const [],
    this.bindCount,
    this.skipReason,
  });

  /// `lib/…/file.dart:line` of the call.
  final String location;

  /// The complete SQL text, or null when [skipReason] says why it is unknown.
  final String? sql;

  /// Postgres type per bind as `drift_postgres` sends it; `unknown` (inferred
  /// by the server) when the Dart source does not spell the type.
  final List<String> parameterTypes;

  /// Number of binds, or null when the list is built at runtime.
  final int? bindCount;

  final RawSqlSkip? skipReason;
}

enum RawSqlSkip {
  /// Interpolates or passes a value that is only known at runtime.
  runtimeText('SQL text is assembled at runtime'),

  /// `SET`, `LOCK`, `CREATE …`: PREPARE accepts only query statements.
  notPreparable('utility statement, PREPARE does not accept it');

  const RawSqlSkip(this.description);

  final String description;
}

const _customCalls = {
  'customSelect',
  'customStatement',
  'customUpdate',
  'customInsert',
  'customWriteReturning',
};

final _preparable = RegExp(
  r'^(?:\s|--[^\n]*(?:\n|$)|/\*.*?\*/|\()*(?:select|with|insert|update|delete|merge|values)\b',
  caseSensitive: false,
  dotAll: true,
);

/// Every raw SQL call of the server's `lib/`, sorted by location. Migrations
/// are left out: they are only valid against the schema of their own version.
///
/// [values] gives interpolated expressions this reader does not evaluate, by
/// their source text (`BeaconStatus.open.smallintValue`).
List<RawSqlCall> readServerRawSql(
  Directory lib, {
  Map<String, Object> values = const {},
}) {
  final paths = [
    for (final file in lib.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.dart') &&
          !file.path.contains('/migration/') &&
          !RegExp(r'\.(g|config|freezed)\.dart$').hasMatch(file.path))
        file.path,
  ]..sort();
  return readRawSql({
    for (final path in paths) path: File(path).readAsStringSync(),
  }, values: values);
}

/// Extracts the raw SQL calls of [sources] (path to Dart source).
List<RawSqlCall> readRawSql(
  Map<String, String> sources, {
  Map<String, Object> values = const {},
}) {
  final units = {
    for (final MapEntry(:key, :value) in sources.entries)
      key: parseString(content: value, path: key),
  };
  final constants = _Constants(values)..addAll(units.values.map((u) => u.unit));
  final calls = <RawSqlCall>[];
  for (final MapEntry(:key, value: result) in units.entries) {
    result.unit.accept(
      _CallVisitor((node) {
        final line = result.lineInfo.getLocation(node.offset).lineNumber;
        calls.add(_readCall(node, '$key:$line', constants));
      }),
    );
  }
  return calls;
}

RawSqlCall _readCall(
  MethodInvocation node,
  String location,
  _Constants constants,
) {
  final arguments = node.argumentList.arguments;
  final positional = [
    for (final argument in arguments)
      if (argument is! NamedArgument) argument,
  ];
  final sql = positional.isEmpty
      ? null
      : constants.textOf(positional.first as Expression);
  if (sql == null) {
    return RawSqlCall(location: location, skipReason: RawSqlSkip.runtimeText);
  }
  if (!_preparable.hasMatch(sql)) {
    return RawSqlCall(
      location: location,
      sql: sql,
      skipReason: RawSqlSkip.notPreparable,
    );
  }
  final Expression? binds;
  if (node.methodName.name == 'customStatement') {
    binds = positional.length > 1 ? positional[1] as Expression : null;
  } else {
    binds = arguments
        .whereType<NamedArgument>()
        .where((a) => a.name.lexeme == 'variables')
        .firstOrNull
        ?.argumentExpression;
  }
  final elements = switch (binds) {
    null => const <CollectionElement>[],
    ListLiteral(:final elements)
        when elements.every((element) => element is Expression) =>
      elements,
    _ => null,
  };
  return RawSqlCall(
    location: location,
    sql: sql,
    bindCount: elements?.length,
    parameterTypes: [
      for (final element in elements ?? const <CollectionElement>[])
        _bindType(element as Expression, node.root as CompilationUnit),
    ],
  );
}

/// The type `drift_postgres` declares for a bind (`_BoundArguments`).
String _bindType(Expression bind, CompilationUnit unit) {
  final source = bind.toSource().replaceAll(RegExp(r'\s'), '');
  // A typed value or custom type wins over the Dart type it is wrapped in.
  final typed = RegExp(
    r'(?:TypedValue(?:<[^(]*>)?\((?:pg\.)?Type|PgTypes)\.(\w+)',
  ).allMatches(source).map((m) => _postgresTypes[m[1]] ?? 'unknown').toSet();
  if (typed.isNotEmpty) return typed.length == 1 ? typed.single : 'unknown';
  final constructor = RegExp(
    r'^(?:const)?Variable(?:\.(with\w+)|<([\w<>]+)\??>)\(',
  ).firstMatch(source);
  if (constructor != null) {
    // A second argument is a custom type held in a variable.
    return _dartTypes[constructor[1] ?? constructor[2]] ?? 'unknown';
  }
  if (bind is MethodInvocation && bind.target == null) {
    // `_timestamp(now)`: a private helper of the same file returning a bind.
    final bodies = <Expression>[];
    unit.accept(_HelperVisitor(bind.methodName.name, bodies));
    if (bodies.length == 1 && bodies.single is! SimpleIdentifier) {
      final body = bodies.single;
      if (body is MethodInvocation &&
          (body.methodName.name == 'Variable' ||
              body.methodName.name == 'TypedValue')) {
        return _bindType(body, unit);
      }
    }
  }
  // A plain value: `Variable(userId)`, or a `customStatement` argument.
  final value = switch (bind) {
    MethodInvocation(:final methodName, :final argumentList)
        when methodName.name == 'Variable' &&
            argumentList.arguments.length == 1 =>
      argumentList.arguments.single,
    _ => bind,
  };
  return switch (value) {
    IntegerLiteral() => 'bigint',
    BooleanLiteral() => 'boolean',
    StringLiteral() => 'text',
    SimpleIdentifier() => _dartTypes[_parameterType(value)] ?? 'unknown',
    _ => 'unknown',
  };
}

/// The declared type of the function parameter [identifier] names, if any.
String? _parameterType(SimpleIdentifier identifier) {
  for (AstNode? node = identifier; node != null; node = node.parent) {
    final parameters = switch (node) {
      FunctionExpression() => node.parameters,
      MethodDeclaration() => node.parameters,
      _ => null,
    };
    for (final parameter in parameters?.parameters ?? <FormalParameter>[]) {
      if (parameter.name?.lexeme != identifier.name) continue;
      final match = RegExp(
        r'(\w+(?:<\w+>)?)\??\s+\w+$',
      ).firstMatch(parameter.toSource().split('=').first.trim());
      return match?.group(1);
    }
    if (node is Block &&
        node.statements.whereType<VariableDeclarationStatement>().any(
          (s) => s.variables.variables.any(
            (v) => v.name.lexeme == identifier.name,
          ),
        )) {
      return null;
    }
  }
  return null;
}

const _dartTypes = {
  'withString': 'text',
  'String': 'text',
  'withInt': 'bigint',
  'int': 'bigint',
  'BigInt': 'bigint',
  'withBool': 'boolean',
  'bool': 'boolean',
  'withReal': 'double precision',
  'double': 'double precision',
  'List<int>': 'bytea',
  'Uint8List': 'bytea',
};

const _postgresTypes = {
  'bigInteger': 'bigint',
  'bigIntArray': 'bigint[]',
  'bigIntegerArray': 'bigint[]',
  'boolean': 'boolean',
  'booleanArray': 'boolean[]',
  'byteArray': 'bytea',
  'byteArrayArray': 'bytea[]',
  'date': 'date',
  'double': 'double precision',
  'doubleArray': 'double precision[]',
  'integer': 'integer',
  'integerArray': 'integer[]',
  'json': 'json',
  'jsonb': 'jsonb',
  'smallInteger': 'smallint',
  'smallIntegerArray': 'smallint[]',
  'text': 'text',
  'textArray': 'text[]',
  'timestampTz': 'timestamptz',
  'timestampWithTimezone': 'timestamptz',
  'uuid': 'uuid',
  'uuidArray': 'uuid[]',
};

class _CallVisitor extends RecursiveAstVisitor<void> {
  _CallVisitor(this.onCall);

  final void Function(MethodInvocation) onCall;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (_customCalls.contains(node.methodName.name)) onCall(node);
    super.visitMethodInvocation(node);
  }
}

class _HelperVisitor extends RecursiveAstVisitor<void> {
  _HelperVisitor(this.name, this.bodies);

  final String name;
  final List<Expression> bodies;

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (node.name.lexeme == name) _add(node.body);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.name.lexeme == name) _add(node.functionExpression.body);
    super.visitFunctionDeclaration(node);
  }

  void _add(FunctionBody body) {
    if (body is ExpressionFunctionBody) bodies.add(body.expression);
  }
}

/// Resolves string expressions made only of literals and named constants.
class _Constants {
  _Constants(this._values);

  final Map<String, Object> _values;

  /// `name` (top level) or `Type.name` to initializer; null when two files
  /// declare the same public name, since the import is not resolved here.
  final _global = <String, Expression?>{};
  final _resolving = <Expression>{};

  void addAll(Iterable<CompilationUnit> units) {
    for (final unit in units) {
      for (final declaration in unit.declarations) {
        if (declaration is TopLevelVariableDeclaration) {
          _add('', declaration.variables);
          continue;
        }
        final type = _typeName(declaration);
        if (type == null) continue;
        for (final member in declaration.childEntitiesRecursive) {
          if (member is FieldDeclaration && member.isStatic) {
            _add('$type.', member.fields);
          }
        }
      }
    }
  }

  void _add(String prefix, VariableDeclarationList list) {
    if (!list.isConst && !list.isFinal) return;
    for (final variable in list.variables) {
      final name = '$prefix${variable.name.lexeme}';
      _global[name] = _global.containsKey(name) ? null : variable.initializer;
    }
  }

  String? textOf(Expression expression) {
    switch (expression) {
      case SimpleStringLiteral():
        return expression.value;
      case AdjacentStrings(:final strings):
        return _join(strings.map(textOf));
      case ParenthesizedExpression(:final expression):
        return textOf(expression);
      case BinaryExpression(:final leftOperand, :final rightOperand)
          when expression.operator.lexeme == '+':
        return _join([textOf(leftOperand), textOf(rightOperand)]);
      case StringInterpolation(:final elements):
        return _join(
          elements.map(
            (element) => switch (element) {
              InterpolationString(:final value) => value,
              InterpolationExpression(:final expression) => _valueOf(
                expression,
              ),
            },
          ),
        );
      case SimpleIdentifier() || PrefixedIdentifier():
        return _named(expression, textOf);
      default:
        return null;
    }
  }

  /// Like [textOf], for an interpolated value, which may also be a number.
  String? _valueOf(Expression expression) => switch (expression) {
    _ when _values.containsKey(expression.toSource()) =>
      '${_values[expression.toSource()]}',
    IntegerLiteral(:final value) => value?.toString(),
    SimpleIdentifier() || PrefixedIdentifier() => _named(expression, _valueOf),
    _ => textOf(expression),
  };

  String? _named(Expression name, String? Function(Expression) read) {
    final initializer = switch (name) {
      SimpleIdentifier() => _lookUp(name),
      PrefixedIdentifier() => _global[name.name],
      _ => null,
    };
    if (initializer == null || !_resolving.add(initializer)) return null;
    try {
      return read(initializer);
    } finally {
      _resolving.remove(initializer);
    }
  }

  /// The initializer [identifier] refers to, innermost scope first; null when
  /// it names a parameter, a mutable variable or anything else at runtime.
  Expression? _lookUp(SimpleIdentifier identifier) {
    final name = identifier.name;
    for (AstNode? node = identifier; node != null; node = node.parent) {
      final parameters = switch (node) {
        FunctionExpression() => node.parameters,
        MethodDeclaration() => node.parameters,
        ConstructorDeclaration() => node.parameters,
        _ => null,
      };
      if (parameters != null &&
          parameters.parameters.any((p) => p.name?.lexeme == name)) {
        return null;
      }
      final lists = switch (node) {
        Block() =>
          node.statements.whereType<VariableDeclarationStatement>().map(
            (s) => s.variables,
          ),
        CompilationUnit() =>
          node.declarations.whereType<TopLevelVariableDeclaration>().map(
            (d) => d.variables,
          ),
        _ when _typeName(node) != null =>
          node.childEntitiesRecursive.whereType<FieldDeclaration>().map(
            (f) => f.fields,
          ),
        _ => const <VariableDeclarationList>[],
      };
      for (final list in lists) {
        for (final variable in list.variables) {
          if (variable.name.lexeme != name) continue;
          return list.isConst || list.isFinal ? variable.initializer : null;
        }
      }
      if (node is ForStatement || node is SwitchStatement) {
        // A loop variable or pattern may shadow the name.
        if (RegExp('\\b(?:final|var)\\b[^;)]*\\b$name\\b').hasMatch(
          node.toSource(),
        )) {
          return null;
        }
      }
    }
    return _global[name];
  }

  static String? _join(Iterable<String?> parts) =>
      parts.contains(null) ? null : parts.join();

  /// The name of a class-like declaration, whatever its kind.
  static String? _typeName(AstNode node) => switch (node) {
    ClassDeclaration() ||
    MixinDeclaration() ||
    EnumDeclaration() ||
    ExtensionDeclaration() ||
    ExtensionTypeDeclaration() => RegExp(
      r'\b(?:class|mixin|enum|extension type|extension)\s+(?:const\s+)?(\w+)',
    ).firstMatch(node.toSource())?.group(1),
    _ => null,
  };
}

extension on AstNode {
  /// Members of a declaration, without descending into their bodies.
  Iterable<AstNode> get childEntitiesRecursive sync* {
    for (final child in childEntities.whereType<AstNode>()) {
      yield child;
      if (child is! ClassMember) yield* child.childEntitiesRecursive;
    }
  }
}
