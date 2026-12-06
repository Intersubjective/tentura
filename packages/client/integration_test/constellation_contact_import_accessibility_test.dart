import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/contacts/data/gql/_g/contact_set.req.gql.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom_import.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:web/web.dart' as web;

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'browser accessibility exposes named import checkboxes and counts',
    (
      tester,
    ) async {
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('contact-import-accessibility'),
      );
      await loginAs(tester, fixture.authorEmail);
      final contact = await postGraphQlAsUser(
        email: fixture.authorEmail,
        restoreEmail: fixture.authorEmail,
        request: GContactSetReq(
          (b) => b.vars
            ..subjectUserId = fixture.helperUserId
            ..contactName = 'Boris Lane',
        ),
      );
      expect((contact['data'] as Map)['contactSet'], isTrue);
      await openConstellation(tester);
      expect(
        readConstellationCubit(tester).state.field!.phantoms,
        isEmpty,
        reason: 'The fresh signed-in owner has no active private people',
      );
      final semantics = tester.ensureSemantics();
      try {
        await _openImport(tester, ['Anna Home', ' anna home', 'Boris Lane']);
        expect(find.text('Anna Home'), findsOneWidget);
        final knownContact = _hasLabel(
          RegExp(r'Boris Lane\s+Already on my map'),
        );

        final anna = _checkbox('Anna Home');
        final boris = _checkbox('Boris Lane');
        expect(
          anna,
          isNotNull,
          reason: 'Chrome exposes Anna as a named checkbox',
        );
        expect(
          boris,
          isNotNull,
          reason: 'Chrome exposes Boris as a named checkbox',
        );
        final distinct = RegExp(
          r'\b2\s+contacts?\b.*\b1\s+duplicat',
          caseSensitive: false,
        );
        final initial = (
          _hasLabel(distinct),
          _hasLabel(_capacity(200)),
          _hasLabel(
            RegExp(
              r'\bduplicat(?:e|ed)\b(?!s)|\brepeated\b',
              caseSensitive: false,
            ),
            without: distinct,
          ),
        );

        anna!.click();
        await pumpBounded(tester);
        boris!.click();
        await pumpBounded(tester);
        expect(_checkbox('Anna Home')?.getAttribute('aria-checked'), 'true');
        expect(_checkbox('Boris Lane')?.getAttribute('aria-checked'), 'true');
        final twoSelected = _hasCombinedSelectionCount(2);
        _checkbox('Anna Home')!.click();
        await pumpBounded(tester);
        expect(_checkbox('Anna Home')?.getAttribute('aria-checked'), 'false');
        expect(_checkbox('Boris Lane')?.getAttribute('aria-checked'), 'true');

        expect(
          {
            'distinct contacts and duplicates': initial.$1,
            'capacity': initial.$2,
            'duplicate row': initial.$3,
            'known contact matched on the preview row': knownContact,
            'two selected': twoSelected,
            'one selected after unchecking Anna': _hasCombinedSelectionCount(1),
          },
          {
            'distinct contacts and duplicates': true,
            'capacity': true,
            'duplicate row': true,
            'known contact matched on the preview row': true,
            'two selected': true,
            'one selected after unchecking Anna': true,
          },
        );
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('the browser previews how many rows the owner can still add', (
    tester,
  ) async {
    await launchApp(app.main);
    final fixture = await bootstrapFixture(
      runId: uniqueRunId('contact-import-capacity'),
    );
    await loginAs(tester, fixture.authorEmail);
    final repository = GetIt.I<PhantomRepositoryPort>();
    final seeded = await repository.createBatch(
      rows: [
        for (var index = 1; index <= 198; index++)
          (
            name: 'Existing Person $index',
            phones: <String>[],
            emails: <String>[],
          ),
      ],
      keepContacts: false,
      clientOpId: uniqueRunId('capacity-fixture'),
    );
    expect(seeded.whereType<PhantomImportCreated>(), hasLength(198));
    await openConstellation(tester);
    expect(
      readConstellationCubit(tester).state.field!.phantoms,
      hasLength(198),
    );
    final semantics = tester.ensureSemantics();
    try {
      const names = ['Anna Home', 'Boris Lane', 'Nora James'];
      await _openImport(tester, names);
      final capacity = _hasLabel(_capacity(2));
      final warning = RegExp(
        r'\b1\b.*(?:not be added|won.t be added|cannot be added|can.t be added|skipped)',
        caseSensitive: false,
      );
      expect(find.textContaining(warning), findsNothing);
      for (final name in names) {
        final checkbox = _checkbox(name);
        expect(checkbox, isNotNull, reason: 'The import sheet exposes $name');
        checkbox!.click();
        await pumpBounded(tester);
        expect(_checkbox(name)?.getAttribute('aria-checked'), 'true');
      }
      final warnedBeforeImport = finderHasMatch(
        find.textContaining(warning).hitTestable(),
      );

      await tapConstellationControl(tester, find.text('Import'));
      await pumpUntilVisible(
        tester,
        find.text('Remove someone not on Tentura yet first.'),
      );
      expect(find.text('Already on my map'), findsNWidgets(2));
      for (final name in names.take(2)) {
        expect(
          _hasLabel(RegExp('${RegExp.escape(name)}\\s+Already on my map')),
          isTrue,
          reason: 'The server created $name',
        );
      }
      expect(
        _hasLabel(
          RegExp(r'Nora James\s+Remove someone not on Tentura yet first\.'),
        ),
        isTrue,
        reason: 'The server refused the third selected contact',
      );

      expect(
        (capacity, warnedBeforeImport),
        (true, true),
        reason:
            'The real owner has two places left and sees the warning before Import',
      );
    } finally {
      semantics.dispose();
    }
  });
}

Future<void> _openImport(WidgetTester tester, List<String> names) async {
  final previousPicker = FilePickerPlatform.instance;
  FilePickerPlatform.instance = _CsvPicker(names);
  addTearDown(() => FilePickerPlatform.instance = previousPicker);

  final l10n = lookupL10n(const Locale('en'));
  await tapConstellationControl(
    tester,
    find.byKey(const Key('constellation.app_bar.create_here')),
  );
  await tapConstellationControl(
    tester,
    find.descendant(
      of: find.byWidgetPredicate((widget) => widget is PopupMenuItem<Object?>),
      matching: find.text(l10n.personCreateAction),
    ),
  );
  await tapConstellationControl(
    tester,
    find.text(l10n.personCreateImportContacts),
  );
}

web.HTMLElement? _checkbox(String name) =>
    web.document.querySelector('[role="checkbox"][aria-label*="$name"]')
        as web.HTMLElement?;

RegExp _capacity(int count) {
  const capacityWords =
      r'\b(?:add|more|remain|available|left|capacity|places?|slots?)';
  final number = '\\b$count\\b';
  return RegExp(
    '(?=.*$number)(?=.*$capacityWords)',
    caseSensitive: false,
  );
}

bool _hasCombinedSelectionCount(int selected) => _hasLabel(
  RegExp(
    '(?=.*\\b2\\s+contacts?\\b)(?=.*\\b$selected\\s+selected\\b)',
    caseSensitive: false,
  ),
);

bool _hasLabel(RegExp pattern, {RegExp? without}) {
  final elements = web.document.querySelectorAll('flt-semantics');
  return Iterable<int>.generate(elements.length).any((index) {
    final element = elements.item(index)! as web.Element;
    final label =
        element.getAttribute('aria-label') ??
        (element.querySelector('flt-semantics') == null
            ? element.textContent
            : null);
    return label != null &&
        pattern.hasMatch(label) &&
        !(without?.hasMatch(label) ?? false);
  });
}

final class _CsvPicker extends FilePickerPlatform {
  _CsvPicker(this.names);

  final List<String> names;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => [_CsvFile(names)];
}

final class _CsvFile extends PlatformFile {
  @override
  String get name => 'contacts.csv';

  _CsvFile(List<String> names)
    : _bytes = Uint8List.fromList(utf8.encode('Name\n${names.join('\n')}\n'));

  final Uint8List _bytes;

  @override
  Uri get uri => Uri.dataFromBytes(_bytes);

  @override
  XFile get xFile => XFile.fromData(_bytes, name: name);

  @override
  Future<int> length() async => _bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => _bytes;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(_bytes);
}
