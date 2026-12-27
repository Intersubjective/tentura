import 'dart:io';
import 'dart:isolate';
// The server VM supports mirrors; the Flutter workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:graphql_schema2/graphql_schema2.dart' show GraphQLObjectField;
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;

// Test driver for the Field activity read. The brief fixes the name of the port
// and what goes in and comes out, but not the name of its method or the shape
// of its entity. They are found here by what they are: parameters by type and
// name, results by the contract's own field names. A static import would also
// turn "there is no such read yet" into a compile error of the whole suite.
// If a correct solution has a shape this file does not know, extend the driver
// HERE, not the cases or expectations of the suites.
//
// Records are opaque to mirrors; a dynamic call reads entities and records.
// ignore_for_file: avoid_dynamic_calls

const _portName = 'ConstellationActivityPort';

/// One returned row: who, where, and the start of the slot in UTC.
typedef ActivityRow = (String personId, String beaconId, DateTime slot);

/// Reads the activity on [ids] for [viewer], in the order it was returned.
typedef ReadActivity =
    Future<List<ActivityRow>> Function({
      required String viewer,
      required Iterable<String> ids,
      required bool replay,
    });

/// The type under which dependency injection knows the activity read.
Future<Type> constellationActivityPortType() async =>
    (await _portMirror()).reflectedType;

/// The type under which dependency injection knows the activity use case.
/// The caller's imports must reach its file (the DI configuration does).
Future<Type> constellationActivityCaseType() async =>
    (await _caseMirror()).reflectedType;

/// The real use case on top of [port]. The caller's imports must reach its
/// file (`_queries_all.dart` does).
Future<Object> bindActivityCase({
  required Object port,
  required Env env,
  required Logger logger,
}) async => _construct(await _caseMirror(), [port, env, logger]);

/// The `constellationActivity` root field as served by its query class on top
/// of [activityCase]. The caller's imports must reach its file
/// (`_queries_all.dart` does).
Future<GraphQLObjectField<dynamic, dynamic>> bindActivityQueryField(
  Object activityCase,
) async {
  final query = _construct(
    await _classIn(
      'api/controllers/graphql/query',
      RegExp(r'class QueryConstellationActivity\b'),
      _isNamed('QueryConstellationActivity'),
      'QueryConstellationActivity',
    ),
    [activityCase],
  );
  final fields =
      vm.reflect(query).getField(#all).reflectee
          as List<GraphQLObjectField<dynamic, dynamic>>;
  return fields.singleWhere((field) => field.name == 'constellationActivity');
}

Future<vm.ClassMirror> _caseMirror() => _classIn(
  'domain/use_case',
  RegExp(r'class ConstellationActivityCase\b'),
  _isNamed('ConstellationActivityCase'),
  'ConstellationActivityCase',
);

bool Function(vm.ClassMirror) _isNamed(String name) {
  bool accept(vm.ClassMirror type) =>
      vm.MirrorSystem.getName(type.simpleName) == name;
  return accept;
}

/// A new [type], every constructor parameter filled by the value of its type.
Object _construct(vm.ClassMirror type, List<Object> values) {
  final positional = <Object?>[];
  final named = <Symbol, Object?>{};
  vm.MethodMirror? constructor;
  for (final declaration
      in type.declarations.values.whereType<vm.MethodMirror>()) {
    if (declaration.isConstructor && !declaration.isPrivate) {
      constructor = declaration;
      break;
    }
  }
  for (final vm.ParameterMirror parameter in constructor!.parameters) {
    Object? match;
    for (final value in values) {
      if (vm.reflect(value).type.isSubtypeOf(parameter.type)) {
        match = value;
        break;
      }
    }
    if (match == null) {
      if (parameter.isOptional) continue;
      fail(
        'The driver has no value for a required constructor parameter: '
        '${parameter.simpleName}.',
      );
    }
    if (parameter.isNamed) {
      named[parameter.simpleName as Symbol] = match;
    } else {
      positional.add(match);
    }
  }
  return type
          .newInstance(constructor.constructorName, positional, named)
          .reflectee
      as Object;
}

/// The Postgres repository behind the port, on [db].
Future<ReadActivity> bindActivityRepository(TenturaDb db) async {
  final port = await _portMirror();
  final repository = await _classIn(
    'data/repository',
    RegExp('implements[^{]*\\b$_portName\\b'),
    _implements(port),
    'a repository that implements $_portName',
  );
  for (final constructor
      in repository.declarations.values.whereType<vm.MethodMirror>()) {
    if (!constructor.isConstructor || constructor.isPrivate) continue;
    final parameters = <vm.ParameterMirror>[...constructor.parameters];
    if (parameters.length != 1 ||
        !vm.reflect(db).type.isSubtypeOf(parameters.single.type)) {
      continue;
    }
    final named = parameters.single.isNamed;
    final instance = repository.newInstance(
      constructor.constructorName,
      named ? const <Object?>[] : <Object?>[db],
      named
          ? <Symbol, Object?>{parameters.single.simpleName as Symbol: db}
          : const <Symbol, Object?>{},
    );
    return bindActivityRead(instance.reflectee as Object);
  }
  fail('No constructor of the activity repository takes just a TenturaDb.');
}

/// The one method of the port, called on [implementation].
Future<ReadActivity> bindActivityRead(Object implementation) async {
  final port = await _portMirror();
  final methods = <vm.MethodMirror>[
    for (final method in port.declarations.values.whereType<vm.MethodMirror>())
      if (method.isRegularMethod && !method.isStatic && !method.isPrivate)
        method,
  ];
  if (methods.length != 1) {
    fail('$_portName should have one read, found ${methods.length}.');
  }
  final method = methods.single;
  Future<List<ActivityRow>> read({
    required String viewer,
    required Iterable<String> ids,
    required bool replay,
  }) async {
    final positional = <Object?>[];
    final named = <Symbol, Object?>{};
    for (final vm.ParameterMirror parameter in method.parameters) {
      if (parameter.isOptional && !parameter.isNamed) continue;
      final value = _argument(parameter, viewer, ids, replay: replay);
      if (parameter.isNamed) {
        named[parameter.simpleName as Symbol] = value;
      } else {
        positional.add(value);
      }
    }
    final result =
        await (vm
                .reflect(implementation)
                .invoke(method.simpleName, positional, named)
                .reflectee
            as Future<Object?>);
    final events = result is Iterable ? result : _field(result, 'events');
    return [
      for (final Object? event in events! as Iterable<Object?>)
        (
          _field(event, 'personId')! as String,
          _field(event, 'beaconId')! as String,
          _instant(_field(event, 'slot')),
        ),
    ];
  }

  return read;
}

Object _argument(
  vm.ParameterMirror parameter,
  String viewer,
  Iterable<String> ids, {
  required bool replay,
}) {
  final name = vm.MirrorSystem.getName(parameter.simpleName).toLowerCase();
  if (parameter.type.reflectedType == bool) {
    return name.contains('live') != replay;
  }
  if (parameter.type.reflectedType == String) {
    return RegExp('viewer|user|account').hasMatch(name)
        ? viewer
        : kConstellationContext;
  }
  if (parameter.type.simpleName == #Set) {
    return ids.toSet();
  }
  if (const [#List, #Iterable].contains(parameter.type.simpleName)) {
    return ids.toList();
  }
  for (final enumClass in [parameter.type].whereType<vm.ClassMirror>()) {
    if (!enumClass.isEnum) continue;
    final values = enumClass.getField(#values).reflectee as List<Object?>;
    return values.cast<Enum>().firstWhere(
      (value) => value.name.toLowerCase().contains(replay ? 'replay' : 'live'),
    );
  }
  fail('The driver knows no value for the parameter "$name" of the read.');
}

/// Reads a field of an entity or of a record.
Object? _field(Object? row, String name) {
  final dynamic value = row;
  return switch (name) {
    'events' => value.events,
    'personId' => value.personId,
    'beaconId' => value.beaconId,
    _ => value.slot,
  };
}

DateTime _instant(Object? slot) => switch (slot) {
  final DateTime time => time.toUtc(),
  final String text => DateTime.parse(text).toUtc(),
  _ => fail('A slot is an instant, got ${slot.runtimeType}.'),
};

bool _isPort(vm.ClassMirror type) =>
    vm.MirrorSystem.getName(type.simpleName) == _portName;

bool Function(vm.ClassMirror) _implements(vm.ClassMirror port) {
  bool accept(vm.ClassMirror type) =>
      !type.isAbstract && type.isSubtypeOf(port);
  return accept;
}

Future<vm.ClassMirror> _portMirror() => _classIn(
  'domain/port',
  RegExp('class $_portName\\b'),
  _isPort,
  _portName,
);

/// The class that [accept]s, in the files of [directory] that [mention] it.
Future<vm.ClassMirror> _classIn(
  String directory,
  RegExp mention,
  bool Function(vm.ClassMirror type) accept,
  String wanted,
) async {
  final root = await Isolate.resolvePackageUri(
    Uri.parse('package:tentura_server/env.dart'),
  );
  final files = Directory.fromUri(
    root!.resolve('$directory/'),
  ).listSync().whereType<File>().where((file) => file.path.endsWith('.dart'));
  for (final file in files) {
    if (!mention.hasMatch(file.readAsStringSync())) continue;
    final library = await vm.currentMirrorSystem().isolate.loadUri(
      Uri.parse(
        'package:tentura_server/$directory/${file.uri.pathSegments.last}',
      ),
    );
    for (final type
        in library.declarations.values.whereType<vm.ClassMirror>()) {
      if (accept(type)) return type;
    }
  }
  fail(
    'The Field activity read does not exist yet: '
    'lib/$directory has no file with $wanted.',
  );
}
