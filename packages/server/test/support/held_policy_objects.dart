// The server VM supports mirrors; the Flutter workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:tentura_server/env.dart';

// Finds the domain policy objects (such as a rate limiter) that a use case
// holds, whatever its fields are called and however deep they sit. A policy
// that is created on first use is only found after that use.
//
// ignore_for_file: avoid_dynamic_calls

const _serverPackage = 'package:tentura_server/';
const _policyDirectory = '${_serverPackage}domain/policy/';

/// Objects of a class from `domain/policy` that [root] reaches through its
/// fields, static fields, other server objects, lists and maps.
List<Object> heldPolicyObjects(Object root) {
  final found = <Object>[];
  final seen = Set<Object>.identity();

  void visit(Object? value) {
    if (value == null || value is Env || !seen.add(value)) return;
    if (value is Map) {
      value.values.toList().forEach(visit);
      return;
    }
    if (value is Iterable) {
      value.toList().forEach(visit);
      return;
    }
    if (value is Function || value is Record) return;
    final instance = vm.reflect(value);
    final library = '${_libraryOf(instance.type)}';
    if (!library.startsWith(_serverPackage)) return;
    if (library.startsWith(_policyDirectory)) found.add(value);
    var type = _classOf(instance);
    while (type != null && '${_libraryOf(type)}'.startsWith(_serverPackage)) {
      for (final field
          in type.declarations.values.whereType<vm.VariableMirror>()) {
        final target = field.isStatic ? type : instance;
        visit(target.getField(field.simpleName).reflectee as Object?);
      }
      type = type.superclass;
    }
  }

  visit(root);
  return found;
}

/// Nullable, because walking up the superclasses ends in null.
vm.ClassMirror? _classOf(vm.InstanceMirror instance) => instance.type;

Object? _libraryOf(Object? type) {
  final dynamic mirror = type;
  return mirror.owner.uri as Object?;
}
