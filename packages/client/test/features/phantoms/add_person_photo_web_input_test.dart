@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:ui' as ui;
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:image/image.dart' as img;
import 'package:logging/logging.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/app/platform/text_input_focus.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_create_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

const _personId = 'PH0123456789ab';
const _name = 'Anna';
const _open = 'Open add-person sheet';

void main() {
  restoreTextInputFocusAfterSemanticsBlur();
  final dispatcher =
      TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher;
  // Start with platform semantics enabled so the first real semantics DOM
  // update doesn't acquire an extra framework handle during a widget test.
  setUpAll(() => dispatcher.semanticsEnabledTestValue = true);
  tearDownAll(dispatcher.clearSemanticsEnabledTestValue);

  for (final (language, surface) in [
    ('en', const Size(1440, 900)),
    ('ru', kPhoneSurface),
  ]) {
    testWidgets(
      'Adding a photo while editing a name is safe on web ($language)',
      (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = surface;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final gallery = _Gallery();
        final engineErrors = _observeBrowserTextInput(tester, gallery);
        final photo = ImagePicked(
          bytes: img.encodeJpg(img.Image(width: 4, height: 4)),
          fileName: 'portrait.png', // The repository normalizes PNG to JPEG.
        );
        final sent = <WireSent>[];
        await withRemoteWire(
          {
            'PersonTags': {'personTags': []},
            'PhantomCreate': {'phantomCreate': _personId},
            'PersonPrivateAvatarUpload': {'personPrivateAvatarUpload': true},
          },
          sent,
          (remote) async {
            final realtime = buildTestRealtimeSync();
            final tags = PeopleTagsCase(
              PeopleTagsRepository(remote),
              realtime.case_,
              env: const Env(),
              logger: Logger.detached('AddPersonPhotoWebInput'),
            );
            final services = GetIt.I..pushNewScope();
            services
              ..registerSingleton<RemoteApiService>(remote)
              ..registerSingleton<PhantomRepositoryPort>(
                PhantomRepository(remote),
              )
              ..registerSingleton<PeopleTagsCase>(tags)
              ..registerSingleton<ImageRepository>(gallery);
            addTearDown(() async {
              await services.popScope();
              await tags.dispose();
              await realtime.port.dispose();
            });

            try {
              await tester.pumpWidget(
                MaterialApp(
                  theme: TenturaTheme.light(),
                  locale: Locale(language),
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  builder: (_, _) => Navigator(
                    // Exercise the handoff where the popup doesn't take focus
                    // away from Name before the gallery opens.
                    requestFocus: false,
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (context) => Scaffold(
                        body: TextButton(
                          onPressed: () => unawaited(
                            showAddPerson(
                              context,
                              position: null,
                              onImportContacts: (_) async {},
                            ),
                          ),
                          child: const Text(_open),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              final open = find.text(_open);
              final l10n = L10n.of(tester.element(open))!;
              await tester.tap(open);
              await tester.pumpAndSettle();
              final name = find.widgetWithText(
                TextField,
                l10n.personCreateName,
              );
              await tester.tap(name);
              await tester.pumpAndSettle();
              final editor = _activeBrowserInput();
              expect(editor, isNotNull, reason: 'Name opens a real DOM input');
              editor!
                ..value = _name
                ..dispatchEvent(web.Event('input'));
              await tester.pumpAndSettle();
              expect(find.text(_name), findsOneWidget);

              // Accessibility activation, unlike a pointer down outside the
              // text field, doesn't unfocus it before opening the popup.
              _activate(tester, find.byTooltip(l10n.personCreateAvatar));
              await tester.pumpAndSettle();
              _activate(tester, find.text(l10n.personPhotoAdd));
              await tester.pumpAndSettle();
              expect(gallery.opened, isTrue);
              gallery.result.complete(photo);
              await tester.pumpAndSettle();
              expect(find.byType(Image), findsOneWidget);
              expect(find.text(_name), findsOneWidget);
              expect(
                sent.where(
                  (request) => request.operationName == 'PhantomCreate',
                ),
                isEmpty,
              );

              await tester.tap(find.text(l10n.personCreateAddToMap));
              await tester.pumpAndSettle();
              expect(
                find.text(l10n.personAddedToMapHeading(_name)),
                findsOneWidget,
              );
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              // Drain the web transport's deferred timeout on the fake clock.
              await tester.pump(const Duration(seconds: kRequestTimeout));
            }
          },
          useSeedAuth: true,
        );
        final create = sent.singleWhere(
          (request) => request.operationName == 'PhantomCreate',
        );
        expect(create.variables['name'], _name);
        final upload = sent.singleWhere(
          (request) => request.operationName == 'PersonPrivateAvatarUpload',
        );
        expect(upload.variables['subjectPhantomId'], _personId);
        expect(tester.takeException(), isNull);
        for (final error in engineErrors) {
          debugPrint('Browser text input threw: $error');
        }
        expect(
          engineErrors,
          isEmpty,
          reason: 'Opening the gallery must not crash the browser text editor',
        );
      },
    );
  }
}

final class _Gallery extends ImageRepository {
  final result = Completer<ImagePicked?>();
  bool opened = false;

  @override
  Future<ImagePicked?> pickImage() {
    opened = true;
    return result.future;
  }
}

void _activate(WidgetTester tester, Finder finder) {
  final node = tester.getSemantics(finder);
  expect(node.getSemanticsData().hasAction(ui.SemanticsAction.tap), isTrue);
  node.owner!.performAction(node.id, ui.SemanticsAction.tap);
}

web.HTMLInputElement? _activeBrowserInput() {
  var active = web.document.activeElement;
  while (true) {
    final inner = active?.shadowRoot?.activeElement;
    if (inner == null) break;
    active = inner;
  }
  return active != null && active.isA<web.HTMLInputElement>()
      ? active as web.HTMLInputElement
      : null;
}

List<String> _observeBrowserTextInput(WidgetTester tester, _Gallery gallery) {
  final previous = ui_web.TestEnvironment.instance;
  // Widget tests normally stub the text-input channel. Route it to the real
  // web engine so the test observes the actual failure, not a mock exception.
  ui_web.TestEnvironment.setUp(
    const ui_web.TestEnvironment(
      forceTestFonts: true,
      disableFontFallbacks: true,
      defaultToTestUrlStrategy: true,
    ),
  );
  final messenger = tester.binding.defaultBinaryMessenger;
  final channel = SystemChannels.textInput;
  addTearDown(() {
    messenger.setMockMessageHandler(channel.name, null);
    ui_web.TestEnvironment.setUp(previous);
  });

  final errors = <String>[];
  messenger.setMockMessageHandler(channel.name, (data) {
    final reply = Completer<ByteData?>();
    final method = channel.codec.decodeMethodCall(data).method;
    try {
      if (gallery.opened &&
          !gallery.result.isCompleted &&
          method == 'TextInput.updateConfig') {
        // Stand in for the native chooser taking browser focus just before
        // the in-flight config update (#1403's activeDomElement crash).
        _activeBrowserInput()?.blur();
      }
      ui.PlatformDispatcher.instance.sendPlatformMessage(
        channel.name,
        data,
        reply.complete,
      );
    } on Object catch (error, stack) {
      errors.add('$error\n${stack.toString().split('\n').take(8).join('\n')}');
      reply.complete(null);
    }
    return reply.future;
  });
  return errors;
}
