import 'dart:io';
import 'dart:isolate';
// The server VM supports mirrors; the Flutter workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/port/user_profile_batch_lookup_port.dart';
import 'package:tentura_server/env.dart';

// Test driver for the Field activity eligibility suite. The plan fixes the file
// of the SQL fragment and the behaviour, but no Dart names. So the fragment and
// the repository method are found by what they are, not by what they are called:
// names, parameter order and the class of the method are free. If a correct
// solution has a shape this file does not know, extend the driver HERE, not the
// cases or expectations of the suite.

const _directory = 'lib/data/repository';
const _fragmentFile = 'field_activity_eligibility_sql.dart';

/// Reads the eligible ones of `ids` for the viewer.
typedef ReadEligibleIds =
    Future<Set<String>> Function(String viewerId, Set<String> ids);

Future<vm.LibraryMirror> _load(String file) => vm
    .currentMirrorSystem()
    .isolate
    .loadUri(Uri.parse('package:tentura_server/data/repository/$file'));

Future<Directory> _repositories() async {
  final uri = await Isolate.resolvePackageUri(
    Uri.parse('package:tentura_server/data/repository/$_fragmentFile'),
  );
  if (uri == null || !File.fromUri(uri).existsSync()) {
    fail(
      'Nothing decides yet which objects count for Field activity: '
      '$_directory/$_fragmentFile is missing.',
    );
  }
  return File.fromUri(uri).parent;
}

bool _isText(vm.TypeMirror type) => type.reflectedType == String;

bool _isTextList(vm.TypeMirror type) =>
    const [#Set, #List, #Iterable].contains(type.simpleName) &&
    type.typeArguments.length == 1 &&
    _isText(type.typeArguments.single);

bool _isFutureOfTextList(vm.TypeMirror type) =>
    type.simpleName == #Future &&
    type.typeArguments.length == 1 &&
    _isTextList(type.typeArguments.single);

/// The method of a repository that takes a viewer and a list of ids and gives
/// back ids. Only files that use the fragment are searched.
Future<ReadEligibleIds> bindEligibleIdsReader(
  TenturaDb db,
  UserProfileBatchLookup profiles,
  Env env,
) async {
  final directory = await _repositories();
  final factory = _Factory(directory, [
    db,
    profiles,
    env,
    Logger('FieldActivityEligibilityTest'),
  ]);
  final files = [
    for (final file in _dartFiles(directory))
      if (file.path.endsWith('/$_fragmentFile') ||
          file.readAsStringSync().contains(_fragmentFile))
        file.uri.pathSegments.last,
  ]..sort();

  final found = <({String name, ReadEligibleIds read})>[];
  final skipped = <String>[];
  for (final file in files) {
    final library = await _load(file);
    for (final type
        in library.declarations.values.whereType<vm.ClassMirror>()) {
      if (type.isPrivate || type.isAbstract) continue;
      for (final method
          in type.declarations.values.whereType<vm.MethodMirror>()) {
        if (!_reducesIds(method)) continue;
        final name =
            '${vm.MirrorSystem.getName(type.simpleName)}.'
            '${vm.MirrorSystem.getName(method.simpleName)}';
        final arguments = _bindArguments(method);
        if (arguments == null) {
          skipped.add('$name: a required parameter is unknown to the driver');
          continue;
        }
        final instance = await factory.create(type);
        if (instance == null) {
          skipped.add('$name: ${factory.problems.join('; ')}');
          continue;
        }
        found.add((
          name: name,
          read: (viewerId, ids) async {
            final (positional, named) = arguments(viewerId, ids);
            final result = instance
                .invoke(method.simpleName, positional, named)
                .reflectee;
            return (await (result as Future<Iterable<String>>)).toSet();
          },
        ));
      }
    }
  }
  // Another read with the same signature may live next to it.
  final candidates = found.length > 1
      ? [
          for (final f in found)
            if (RegExp(
              'eligib|activity',
              caseSensitive: false,
            ).hasMatch(f.name.split('.').last))
              f,
        ]
      : found;
  if (candidates.length != 1) {
    fail(
      'Expected one repository method that reduces ids to the ones that count '
      'for the activity of a viewer, found ${[for (final f in found) f.name]} '
      'in $files. Skipped: $skipped.',
    );
  }
  return candidates.single.read;
}

Iterable<File> _dartFiles(Directory directory) => directory
    .listSync()
    .whereType<File>()
    .where((file) => file.path.endsWith('.dart'));

/// Builds a repository from its own constructor, by parameter type: the given
/// objects first, then other repositories, each built the same way.
final class _Factory {
  _Factory(this._directory, this._known);

  final Directory _directory;
  final List<Object> _known;
  final problems = <String>{};

  Future<vm.InstanceMirror?> create(
    vm.ClassMirror type, [
    int depth = 0,
  ]) async {
    final constructors = <vm.MethodMirror>[
      for (final method
          in type.declarations.values.whereType<vm.MethodMirror>())
        if (method.isConstructor && !method.isPrivate) method,
    ];
    for (final constructor in constructors) {
      final positional = <Object?>[];
      final named = <Symbol, Object?>{};
      var complete = true;
      for (final vm.ParameterMirror p in constructor.parameters) {
        // Mirrors report named parameters as optional even when required, so
        // a named one is given whenever a value for it is known.
        if (p.isOptional && !p.isNamed) continue;
        if (p.hasDefaultValue) continue;
        final value = await _valueFor(p.type, depth);
        if (p.isNamed) {
          if (value != null) named[p.simpleName] = value;
        } else if (value == null) {
          complete = false;
          problems.add(
            'no value for ${vm.MirrorSystem.getName(p.type.simpleName)}',
          );
        } else {
          positional.add(value);
        }
      }
      if (!complete) continue;
      try {
        return type.newInstance(constructor.constructorName, positional, named);
        // A required named parameter without a known value shows up only here.
        // ignore: avoid_catching_errors
      } on Error catch (error) {
        problems.add('$error');
      }
    }
    return null;
  }

  Future<Object?> _valueFor(vm.TypeMirror wanted, int depth) async {
    // A probe or another callback is never supplied, nor is a plain value.
    if (_isPlainOrCallback(wanted)) return null;
    for (final object in _known) {
      if (vm.reflect(object).type.isSubtypeOf(wanted)) return object;
    }
    if (depth == 3) return null;
    final name = vm.MirrorSystem.getName(wanted.simpleName);
    final mention = RegExp('\\b${RegExp.escape(name)}\\b');
    for (final file in _dartFiles(_directory)) {
      final source = file.readAsStringSync();
      if (!mention.hasMatch(source) ||
          RegExp(r'^part of\b', multiLine: true).hasMatch(source)) {
        continue;
      }
      final library = await _load(file.uri.pathSegments.last);
      for (final type
          in library.declarations.values.whereType<vm.ClassMirror>()) {
        if (type.isPrivate || type.isAbstract || !type.isSubtypeOf(wanted)) {
          continue;
        }
        final instance = await create(type, depth + 1);
        if (instance == null) continue;
        final value = instance.reflectee as Object;
        _known.add(value);
        return value;
      }
    }
    return null;
  }
}

bool _isPlainOrCallback(vm.TypeMirror type) =>
    [type].whereType<vm.FunctionTypeMirror>().isNotEmpty ||
    const [#dynamic, #Object, #String, #int, #bool, #double].contains(
      type.simpleName,
    );

/// A public method that takes a collection of ids and returns one later.
bool _reducesIds(vm.MethodMirror method) {
  if (method.isPrivate || method.isStatic || !method.isRegularMethod) {
    return false;
  }
  if (!_isFutureOfTextList(method.returnType)) return false;
  for (final vm.ParameterMirror p in method.parameters) {
    if (_isTextList(p.type)) return true;
  }
  return false;
}

/// Fills the parameters by type and, where a type is not enough, by name.
/// Null when a required positional parameter has no obvious value.
(List<Object?>, Map<Symbol, Object?>) Function(String, Set<String>)?
_bindArguments(vm.MethodMirror method) {
  final given = <({Symbol symbol, String name, bool named, _Input? input})>[];
  for (final vm.ParameterMirror p in method.parameters) {
    if (p.hasDefaultValue || (p.isOptional && !p.isNamed)) continue;
    given.add((
      symbol: p.simpleName,
      name: _nameOf(p),
      named: p.isNamed,
      input: _inputOf(p),
    ));
  }
  final texts = [
    for (final p in given)
      if (p.input == _Input.text) p.name,
  ];
  final viewers = texts.length == 1
      ? texts
      : [
          for (final name in texts)
            if (RegExp('viewer|user|account').hasMatch(name)) name,
        ];
  final lists = given.where(
    (p) => p.input == _Input.ids || p.input == _Input.idList,
  );
  if (viewers.length != 1 || lists.length != 1) return null;
  if (given.any((p) => !p.named && p.input == null)) return null;

  return (viewerId, ids) {
    final positional = <Object?>[];
    final named = <Symbol, Object?>{};
    for (final p in given) {
      final value = switch (p.input) {
        null => null,
        // A text besides the viewer is the visibility context; '' is the
        // default one.
        _Input.text => p.name == viewers.single ? viewerId : '',
        _Input.ids => ids,
        _Input.idList => ids.toList(),
        // A limit, above the 400 ids the suite asks for.
        _Input.number => 1000,
        _Input.time => DateTime.now().toUtc(),
      };
      if (!p.named) {
        positional.add(value);
      } else if (value != null) {
        named[p.symbol] = value;
      }
    }
    return (positional, named);
  };
}

enum _Input { text, ids, idList, number, time }

_Input? _inputOf(vm.ParameterMirror p) {
  if (_isText(p.type)) return _Input.text;
  if (_isTextList(p.type)) {
    return p.type.simpleName == #List ? _Input.idList : _Input.ids;
  }
  if (p.type.simpleName == #int) return _Input.number;
  if (p.type.simpleName == #DateTime) return _Input.time;
  return null;
}

String _nameOf(vm.ParameterMirror parameter) =>
    vm.MirrorSystem.getName(parameter.simpleName).toLowerCase();

/// A statement that runs the fragment alone over the ids `$2` for the viewer
/// `$1` and returns the ids that pass.
Future<String> eligibilityFragmentStatement() async {
  await _repositories();
  final library = await _load(_fragmentFile);
  final declarations = library.declarations.values;
  final names = <Symbol>[
    for (final field in declarations.whereType<vm.VariableMirror>())
      if (!field.isPrivate && _isText(field.type)) field.simpleName,
    for (final method in declarations.whereType<vm.MethodMirror>())
      if (!method.isPrivate && method.isGetter && _isText(method.returnType))
        method.simpleName,
  ];
  final builders = <vm.MethodMirror>[
    for (final method in declarations.whereType<vm.MethodMirror>())
      if (!method.isPrivate &&
          method.isRegularMethod &&
          _isText(method.returnType) &&
          _needsOnlyText(method))
        method,
  ];
  final texts = <String>[
    for (final name in names) library.getField(name).reflectee as String,
    for (final builder in builders) _build(library, builder),
  ];
  // The whole rule names publication and the Field's visibility function; the
  // parts it is made of (the Post rule, the mute) do not name both.
  final whole = [
    for (final text in texts)
      if (text.contains('published_at') && text.contains('field_item_visible'))
        text,
  ];
  if (whole.length != 1) {
    fail(
      'Expected one public fragment for the whole rule in $_fragmentFile, '
      'found ${whole.length}.',
    );
  }
  final fragment = whole.single.trim();
  final isQuery = RegExp(
    r'^\(?\s*(--[^\n]*\n\s*)*(SELECT|WITH)\b',
    caseSensitive: false,
  ).hasMatch(fragment);
  return isQuery
      ? 'SELECT q.* FROM ($fragment) q'
      : 'SELECT b.id FROM public.beacon b '
            'WHERE b.id = ANY(\$2::text[]) AND ($fragment)';
}

/// Parameters with a default keep it, whatever their type.
bool _needsOnlyText(vm.MethodMirror method) {
  for (final vm.ParameterMirror p in method.parameters) {
    if (!p.isOptional && !_isText(p.type)) return false;
  }
  return true;
}

String _build(vm.LibraryMirror library, vm.MethodMirror builder) {
  final positional = <String>[];
  final named = <Symbol, String>{};
  for (final vm.ParameterMirror p in builder.parameters) {
    if (p.hasDefaultValue || (p.isOptional && !_isText(p.type))) continue;
    if (p.isNamed) {
      named[p.simpleName] = _sqlArgument(p);
    } else {
      positional.add(_sqlArgument(p));
    }
  }
  return library.invoke(builder.simpleName, positional, named).reflectee
      as String;
}

String _sqlArgument(vm.ParameterMirror parameter) {
  final name = _nameOf(parameter);
  if (name.contains('viewer')) return r'$1';
  if (name.contains('ids')) return r'$2::text[]';
  return 'b';
}
