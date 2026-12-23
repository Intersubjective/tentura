import 'dart:io';

/// Whether the suite in [file], or a suite it runs, calls [tool] in a test:
/// by its literal name, through the test [constant] that holds the name, or
/// through one of the [helpers], when the fixtures the suite imports define
/// that helper and its own body calls the tool. A helper of the same name that
/// does something else is no evidence.
/// Merely mentioning the name in a string or an expectation does not count.
/// Shared fixtures and inventory tests name every tool, so they prove nothing.
bool suiteCalls(
  File file,
  String tool, {
  required String constant,
  List<String> helpers = const [],
}) {
  if (file.path.endsWith('_inventory_test.dart')) return false;
  final body = _code(file);
  bool calls(String code) => _callsTool(code, tool, constant);
  bool callsHelper(String code, String helper) =>
      RegExp('(?<!\\w)$helper\\(').hasMatch(code);

  final reachable = helpers.isEmpty
      ? const <String>[]
      : [for (final path in _reachable(file)) _code(File(path))];
  final definitions = {
    for (final helper in helpers)
      helper: [
        for (final code in reachable) ..._declarations(code, helper),
      ],
  };
  // A helper may delegate to another one, so grow the proven set until stable.
  // Every reachable definition must qualify: a homonym makes it ambiguous.
  final proven = <String>{};
  for (var before = -1; before != proven.length;) {
    before = proven.length;
    for (final MapEntry(key: helper, value: found) in definitions.entries) {
      if (found.isNotEmpty &&
          found.every(
            (code) =>
                calls(code) ||
                proven.any((p) => p != helper && callsHelper(code, p)),
          )) {
        proven.add(helper);
      }
    }
  }
  if (RegExp(r'\btest\(').hasMatch(body) &&
      (calls(body) || proven.any((h) => RegExp('\\.$h\\(').hasMatch(body)))) {
    return true;
  }
  return _relatives(file)
      .where((path) => path.endsWith('_test.dart'))
      .any(
        (path) => suiteCalls(
          File(path),
          tool,
          constant: constant,
          helpers: helpers,
        ),
      );
}

final _directive = RegExp(
  r"^(?:import|export)\s+'([^']+)'[^;]*;",
  multiLine: true,
);

/// The source of [file] without directives and line comments.
String _code(File file) => file
    .readAsStringSync()
    .replaceAll(_directive, '')
    .replaceAll(RegExp('//.*'), '');

bool _callsTool(String code, String tool, String constant) => RegExp(
  r'(?<!\w)(?:call|read|hierarchy|expectUnavailableLikeUnknown)\(\s*'
  '(?:[\'"]$tool[\'"]|$constant\\b)',
).hasMatch(code);

/// The files [file] imports or exports by relative path.
Iterable<String> _relatives(File file) => _directive
    .allMatches(file.readAsStringSync())
    .map((m) => m[1]!)
    .where((uri) => !uri.contains(':'))
    .map((uri) => file.absolute.uri.resolve(uri).toFilePath());

/// [file] and every file it reaches through relative directives.
Set<String> _reachable(File file) {
  final seen = <String>{};
  final pending = [file.absolute.uri.toFilePath()];
  while (pending.isNotEmpty) {
    final path = pending.removeLast();
    if (seen.add(path)) pending.addAll(_relatives(File(path)));
  }
  return seen;
}

/// The top-level functions and members called [name] in formatted [code], each
/// from its signature up to the next declaration.
Iterable<String> _declarations(String code, String name) => RegExp(
  '^(?:  )?\\w[^\\n=;]*\\s$name\\([\\s\\S]*?(?=^(?:  )?[^\\s})\\]]|(?![\\s\\S]))',
  multiLine: true,
).allMatches(code).map((m) => m[0]!);
