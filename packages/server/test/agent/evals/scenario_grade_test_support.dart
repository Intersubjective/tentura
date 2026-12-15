import 'dart:convert';
// These server tests execute on the Dart VM; the Flutter workspace analyzer
// does not expose the VM-only mirror library.
// ignore: uri_does_not_exist
import 'dart:mirrors';

import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart';
import 'eval_test_support.dart';

Map<String, Object?> scenarioFixture(String name) =>
    jsonDecode(recordedTranscriptFile('$name.json')) as Map<String, Object?>;

// Resolve the new public grading entry points at runtime so the test-first
// baseline executes and reports missing grader behavior, rather than failing
// to compile. The graders themselves belong in the existing grading library.
Object? invokeScenarioGrader(
  Symbol name,
  List<Object> positional, [
  Map<Symbol, Object> named = const {},
]) {
  // Resolve the grading library from an existing public grader rather than
  // depending on the URI under which the test runner loads that library.
  // ignore: undefined_function, cast_to_non_type
  final closure = reflect(gradeConfirmation) as ClosureMirror;
  // The actual owner is the library, since the grader is top-level.
  // ignore: cast_to_non_type
  final library = closure.function.owner! as LibraryMirror;
  expect(
    library.declarations.containsKey(name),
    isTrue,
    // At runtime the VM can render the missing public grader's name.
    // ignore: undefined_identifier
    reason: 'The eval grading API must provide ${MirrorSystem.getName(name)}',
  );
  return library.invoke(name, positional, named).reflectee;
}
