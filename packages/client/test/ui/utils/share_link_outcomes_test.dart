@TestOn('vm')
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/share_link.dart' as links;

const _link = 'https://example.test/invite';
const _payload = 'Join me on Tentura\n$_link';
const _shareChannel = MethodChannel('dev.fluttercommunity.plus/share');

typedef ShareOrCopy =
    Future<Object?> Function(
      BuildContext, {
      required String link,
      String? text,
    });

void main() {
  test(
    'Share delivery keeps its public wrappers and shared utility owners',
    () {
      const sharePath = 'lib/ui/util/share_link.dart';
      const clipboardPath = 'lib/ui/util/copy_text_to_clipboard.dart';
      final wrappers = _functions(File(sharePath));
      for (final (name, namedParameters) in [
        (
          'shareLink',
          [
            ('link', 'String', true),
            ('subject', 'String?', false),
            ('text', 'String?', false),
          ],
        ),
        (
          'copyShareLink',
          [('link', 'String', true), ('text', 'String?', false)],
        ),
      ]) {
        final wrapper = wrappers.singleWhere(
          (node) => node.name.lexeme == name,
        );
        expect(wrapper.returnType?.toSource(), 'Future<void>', reason: name);
        final parameters = wrapper.functionExpression.parameters!.parameters;
        expect(
          parameters
              .where((parameter) => parameter.isPositional)
              .map(
                (parameter) =>
                    (parameter.type?.toSource(), parameter.isRequired),
              ),
          [('BuildContext', true)],
          reason: name,
        );
        expect(
          parameters
              .where((parameter) => parameter.isNamed)
              .map(
                (parameter) => (
                  parameter.name?.lexeme,
                  parameter.type?.toSource(),
                  parameter.isRequired,
                ),
              ),
          unorderedEquals(namedParameters),
          reason: name,
        );
      }

      const owners = {
        'shareLink': sharePath,
        'copyShareLink': sharePath,
        'shareLinkWithOutcome': sharePath,
        'copyShareLinkWithOutcome': sharePath,
        'copyTextToClipboard': clipboardPath,
      };
      final declarations = <String>[];
      final otherUtilities = <String>[];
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
        if (owners.keys.any(source.contains)) {
          for (final declaration in _functions(file, source: source)) {
            final name = declaration.name.lexeme;
            if (owners.containsKey(name)) {
              declarations.add('${file.path}:$name');
            }
          }
        }
        if (file.path != sharePath &&
            file.path != clipboardPath &&
            file.path.startsWith('lib/ui/util/') &&
            RegExp(
              r'package:share_plus/|\bClipboard\s*\.\s*setData\s*\(',
            ).hasMatch(source)) {
          otherUtilities.add(file.path);
        }
      }
      expect(
        otherUtilities,
        isEmpty,
        reason: 'Shared share and clipboard utilities have one owner each.',
      );
      expect(
        declarations,
        unorderedEquals([
          for (final entry in owners.entries) '${entry.value}:${entry.key}',
        ]),
      );
    },
  );

  _registerShareLinkOutcomeTests(
    share: links.shareLinkWithOutcome,
    copy: links.copyShareLinkWithOutcome,
  );
}

Iterable<FunctionDeclaration> _functions(File file, {String? source}) =>
    parseString(
      path: file.path,
      content: source ?? file.readAsStringSync(),
    ).unit.declarations.whereType<FunctionDeclaration>();

// A sealed result can expose the outcome through its concrete variant, while
// an enum exposes the same outcome through its value name.
String? _outcomeName(Object? result) {
  if (result == null) return null;
  if (result is Enum) return result.name;
  const outcomes = {'shared', 'copied', 'cancelled', 'failed'};
  return RegExp('[A-Z]+(?![a-z])|[A-Z]?[a-z]+')
      .allMatches(result.runtimeType.toString())
      .map((match) => match[0]!.toLowerCase())
      .where(outcomes.contains)
      .singleOrNull;
}

enum _SystemShare { completed, dismissed, unavailable, throws }

void _registerShareLinkOutcomeTests({
  required ShareOrCopy share,
  required ShareOrCopy copy,
}) {
  const cases = [
    (
      'reports shared after the system completes sharing',
      _SystemShare.completed,
      false,
      'shared',
    ),
    (
      'reports cancelled after the user dismisses sharing',
      _SystemShare.dismissed,
      false,
      'cancelled',
    ),
    (
      'reports copied when system sharing is unavailable',
      _SystemShare.unavailable,
      false,
      'copied',
    ),
    (
      'reports copied when system sharing throws',
      _SystemShare.throws,
      false,
      'copied',
    ),
    (
      'reports failed when fallback copying is denied',
      _SystemShare.unavailable,
      true,
      'failed',
    ),
    (
      'reports failed when both system sharing and copying throw',
      _SystemShare.throws,
      true,
      'failed',
    ),
    (
      'reports copied when a direct clipboard write succeeds',
      null,
      false,
      'copied',
    ),
    (
      'reports failed when a direct clipboard write throws',
      null,
      true,
      'failed',
    ),
  ];
  for (final (label, systemShare, clipboardDenied, expected) in cases) {
    testWidgets('Share delivery $label', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final shared = <Object?>[];
      final copied = <Object?>[];
      messenger
        ..setMockMethodCallHandler(_shareChannel, (call) async {
          expect(call.method, 'share');
          shared.add((call.arguments as Map<Object?, Object?>)['text']);
          return switch (systemShare) {
            _SystemShare.completed => 'dev.fluttercommunity.plus/share/success',
            _SystemShare.dismissed => '',
            _SystemShare.unavailable =>
              'dev.fluttercommunity.plus/share/unavailable',
            _SystemShare.throws => throw PlatformException(
              code: 'cannot-open-share-sheet',
            ),
            null => throw StateError('Copy must not open the share sheet'),
          };
        })
        ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map<Object?, Object?>)['text']);
            if (clipboardDenied) {
              throw PlatformException(code: 'clipboard-denied');
            }
          }
          return null;
        });

      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(body: Text('Invite link')),
        ),
      );
      final context = tester.element(find.text('Invite link'));
      final outcome = await (systemShare == null ? copy : share)(
        context,
        link: _link,
        text: _payload,
      );

      expect(shared, systemShare == null ? isEmpty : [_payload]);
      final usesClipboard =
          systemShare != _SystemShare.completed &&
          systemShare != _SystemShare.dismissed;
      expect(copied, usesClipboard ? [_payload] : isEmpty);
      await tester.pumpAndSettle(
        const Duration(milliseconds: 40),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );
      expect(
        (
          outcome: _outcomeName(outcome),
          snackbars: find.byType(SnackBar).evaluate().length,
        ),
        (outcome: expected, snackbars: 0),
      );
    });
  }
}
