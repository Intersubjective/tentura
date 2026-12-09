import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart' as ds;
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/typography_expectations.dart';

const _title = 'Contact details';
const _save = 'Save';
const _cancel = 'Cancel';
const _secondary = 'Use original';
final _dialog = find.byType(AlertDialog);
final _field = find.descendant(
  of: _dialog,
  matching: find.byType(EditableText),
);

typedef _ShowPrompt<T> =
    Future<T?> Function({
      required BuildContext context,
      required String title,
      required String fieldLabel,
      required int maxLength,
      required String confirmLabel,
      required Future<T?> Function(String) onSubmit,
      required List<String> introLines,
      String? helper,
      required String initialValue,
      required int maxLines,
      FormFieldValidator<String>? validator,
      String? secondaryLabel,
      Future<T?> Function()? onSecondary,
    });

Future<Completer<T?>> _open<T>(
  WidgetTester tester, {
  required _ShowPrompt<T> show,
  required Future<T?> Function(String) onSubmit,
  String title = _title,
  List<String> introLines = const [],
  String fieldLabel = 'Name',
  String? helper,
  String initialValue = '',
  int maxLength = 10,
  int maxLines = 1,
  FormFieldValidator<String>? validator,
  String? secondaryLabel,
  Future<T?> Function()? onSecondary,
  Locale locale = const Locale('en'),
}) async {
  final result = Completer<T?>();
  await tester.pumpWidget(
    MaterialApp(
      theme: ds.TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () => unawaited(
              show(
                context: context,
                title: title,
                fieldLabel: fieldLabel,
                maxLength: maxLength,
                confirmLabel: _save,
                onSubmit: onSubmit,
                introLines: introLines,
                helper: helper,
                initialValue: initialValue,
                maxLines: maxLines,
                validator: validator,
                secondaryLabel: secondaryLabel,
                onSecondary: onSecondary,
              ).then(result.complete),
            ),
            child: const Text('Open prompt'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open prompt'));
  await tester.pumpAndSettle();
  expect(
    _dialog,
    findsOneWidget,
    reason: 'Opening the design-system text prompt must display a dialog.',
  );
  return result;
}

Finder _text(String text) => find.descendant(
  of: _dialog,
  matching: find.text(text, findRichText: true),
);

EditableText _editor(WidgetTester tester) =>
    tester.widget<EditableText>(_field);

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(_text(label));
  await tester.pumpAndSettle();
}

Future<void> _expectResult<T>(Completer<T?> result, T? value) async {
  expect(_dialog, findsNothing);
  expect(result.isCompleted, isTrue);
  expect(await result.future, value);
}

Finder get _buttons => find.descendant(
  of: _dialog,
  matching: find.bySubtype<ButtonStyleButton>(),
);

bool _enabled(WidgetTester tester, String label) => tester
    .widget<ButtonStyleButton>(
      find.ancestor(of: _text(label), matching: _buttons),
    )
    .enabled;

void registerTextPromptDialogTests({
  required _ShowPrompt<String> showString,
  required _ShowPrompt<int> showInt,
}) {
  testWidgets('shows configured copy and cancels without submitting', (
    tester,
  ) async {
    final attempts = <String>[];
    const intros = ['Only you can see this.', 'You can change it later.'];
    final result = await _open<String>(
      tester,
      show: showString,
      introLines: intros,
      fieldLabel: 'Private name',
      helper: 'Use a name you recognize.',
      initialValue: 'Ann',
      onSubmit: (text) async {
        attempts.add(text);
        return 'saved';
      },
    );

    for (final text in [
      _title,
      ...intros,
      'Private name',
      'Use a name you recognize.',
      _save,
      _cancel,
    ]) {
      expect(_text(text), findsOneWidget);
    }
    expect(_editor(tester).controller.text, 'Ann');
    expect(_buttons, findsNWidgets(2));

    await _tap(tester, _cancel);
    expect(attempts, isEmpty);
    await _expectResult(result, null);
  });

  testWidgets('counts UTF-16 code units and caps the entered text', (
    tester,
  ) async {
    await _open<String>(
      tester,
      show: showString,
      onSubmit: (text) async => text,
    );
    await tester.enterText(_field, '😀');
    await tester.pump();
    expect(_editor(tester).controller.text, '😀');
    expect(_text('2/10'), findsOneWidget);

    await tester.enterText(_field, 'abcdefghijkl');
    await tester.pump();
    expect(_editor(tester).controller.text, 'abcdefghij');
    expect(_text('10/10'), findsOneWidget);
  });

  testWidgets('invalid input wraps the Russian error at 320 pixels', (
    tester,
  ) async {
    await tester.runAsync(loadBundledBodyFont);
    await tester.binding.setSurfaceSize(const Size(320, 667));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const locale = Locale('ru');
    final message = lookupL10n(locale).displayNameTooShort;
    final attempts = <String>[];
    await _open<String>(
      tester,
      show: showString,
      locale: locale,
      initialValue: 'а',
      validator: (value) => value == 'а' ? message : null,
      onSubmit: (text) async {
        attempts.add(text);
        return 'saved';
      },
    );

    await _tap(tester, _save);
    expect(attempts, isEmpty);
    final error = _text(message);
    expect(error, findsOneWidget);
    final decoration = tester
        .widget<InputDecorator>(
          find.descendant(of: _dialog, matching: find.byType(InputDecorator)),
        )
        .decoration;
    expect(decoration.errorMaxLines, 3);

    final paragraph = tester.renderObject<RenderParagraph>(error);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: message.length),
    );
    expect(boxes.map((box) => box.top).toSet().length, greaterThan(1));
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending submission disables every action until failure', (
    tester,
  ) async {
    final pending = Completer<String?>();
    final attempts = <String>[];
    final result = await _open<String>(
      tester,
      show: showString,
      initialValue: 'Ann',
      secondaryLabel: _secondary,
      onSecondary: () async => 'original',
      onSubmit: (text) {
        attempts.add(text);
        return pending.future;
      },
    );

    await tester.tap(_text(_save));
    await tester.pump();
    for (final label in [_save, _cancel, _secondary]) {
      expect(_enabled(tester, label), isFalse, reason: label);
    }
    await tester.tap(_text(_save));
    await tester.pump();
    expect(attempts, ['Ann']);
    expect(result.isCompleted, isFalse);

    final error = StateError('Save is unavailable');
    pending.completeError(error);
    await tester.pumpAndSettle();
    expect(_text(error.toString()), findsOneWidget);
    expect(result.isCompleted, isFalse);
    for (final label in [_save, _cancel, _secondary]) {
      expect(_enabled(tester, label), isTrue, reason: label);
    }
  });

  final unlocalizedError = StateError('The prompt could not be saved.');
  for (final (label, failSubmit, message) in [
    (
      'localized',
      () => throw const ConnectionUplinkException(),
      const ConnectionUplinkException().toRu,
    ),
    ('unlocalized', () => throw unlocalizedError, unlocalizedError.toString()),
  ]) {
    testWidgets(
      'a $label submit error stays visible until a successful retry',
      (
        tester,
      ) async {
        final attempts = <String>[];
        final result = await _open<String>(
          tester,
          show: showString,
          locale: const Locale('ru'),
          initialValue: 'Анна',
          onSubmit: (text) async {
            attempts.add(text);
            if (attempts.length == 1) failSubmit();
            return 'ok';
          },
        );

        await _tap(tester, _save);
        expect(_text(message), findsOneWidget);
        expect(_editor(tester).controller.text, 'Анна');
        expect(result.isCompleted, isFalse);
        await _tap(tester, _save);
        expect(attempts, ['Анна', 'Анна']);
        await _expectResult(result, 'ok');
      },
    );
  }

  testWidgets('a null submission shows an error and re-enables actions', (
    tester,
  ) async {
    final attempts = <String>[];
    final result = await _open<String>(
      tester,
      show: showString,
      initialValue: 'Ann',
      secondaryLabel: _secondary,
      onSecondary: () async => 'original',
      onSubmit: (text) async {
        attempts.add(text);
        return null;
      },
    );
    final before = tester
        .widgetList<RichText>(
          find.descendant(of: _dialog, matching: find.byType(RichText)),
        )
        .map((text) => text.text.toPlainText().trim())
        .toSet();

    await _tap(tester, _save);
    expect(_dialog, findsOneWidget);
    expect(attempts, ['Ann']);
    expect(_editor(tester).controller.text, 'Ann');
    expect(result.isCompleted, isFalse);
    final after = tester
        .widgetList<RichText>(
          find.descendant(of: _dialog, matching: find.byType(RichText)),
        )
        .map((text) => text.text.toPlainText().trim());
    expect(
      after.any((text) => text.isNotEmpty && !before.contains(text)),
      isTrue,
    );
    for (final label in [_save, _cancel, _secondary]) {
      expect(_enabled(tester, label), isTrue, reason: label);
    }
  });

  testWidgets('passes the current input and returns the submitted integer', (
    tester,
  ) async {
    final attempts = <String>[];
    final result = await _open<int>(
      tester,
      show: showInt,
      initialValue: 'Ann',
      onSubmit: (text) async {
        attempts.add(text);
        return 42;
      },
    );
    await tester.enterText(_field, '  Eve  ');
    await _tap(tester, _save);
    expect(attempts, ['  Eve  ']);
    await _expectResult(result, 42);
  });

  testWidgets('returns the secondary action result without submitting', (
    tester,
  ) async {
    var secondaryCalls = 0;
    final attempts = <String>[];
    final result = await _open<int>(
      tester,
      show: showInt,
      secondaryLabel: _secondary,
      onSecondary: () async {
        secondaryCalls++;
        return 17;
      },
      onSubmit: (text) async {
        attempts.add(text);
        return 42;
      },
    );
    expect(_text(_secondary), findsOneWidget);
    await _tap(tester, _secondary);
    expect(secondaryCalls, 1);
    expect(attempts, isEmpty);
    await _expectResult(result, 17);
  });

  testWidgets('single-line Done submits exactly once', (tester) async {
    final attempts = <String>[];
    final result = await _open<String>(
      tester,
      show: showString,
      onSubmit: (text) async {
        attempts.add(text);
        return 'saved';
      },
    );
    await tester.enterText(_field, 'Ann');
    expect(_editor(tester).textInputAction, TextInputAction.done);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(attempts, ['Ann']);
    await _expectResult(result, 'saved');
  });

  for (final (label, modifier) in [
    ('Ctrl', LogicalKeyboardKey.controlLeft),
    ('Meta', LogicalKeyboardKey.metaLeft),
  ]) {
    testWidgets('multiline input uses Newline and $label+Enter submits once', (
      tester,
    ) async {
      const text = 'First line\nSecond line';
      final attempts = <String>[];
      final result = await _open<String>(
        tester,
        show: showString,
        maxLength: 30,
        maxLines: 3,
        onSubmit: (text) async {
          attempts.add(text);
          return 'saved';
        },
      );
      await tester.enterText(_field, text);
      expect(_editor(tester).maxLines, 3);
      expect(_editor(tester).keyboardType, TextInputType.multiline);
      expect(_editor(tester).textInputAction, TextInputAction.newline);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.testTextInput.receiveAction(TextInputAction.newline);
      await tester.pump();
      expect(attempts, isEmpty);
      expect(result.isCompleted, isFalse);
      expect(_editor(tester).focusNode.hasFocus, isTrue);
      // Native Enter insertion is covered by the Chrome keyboard test.
      await tester.enterText(_field, text);

      await tester.sendKeyDownEvent(modifier);
      try {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      } finally {
        await tester.sendKeyUpEvent(modifier);
      }
      await tester.pumpAndSettle();
      expect(attempts, [text]);
      await _expectResult(result, 'saved');
    });
  }
}
