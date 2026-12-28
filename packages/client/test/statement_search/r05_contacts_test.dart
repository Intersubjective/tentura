// People who are not on Tentura yet: adding, editing, importing and linking
// them without private capabilities, and what this device keeps about them.
//
// The whole app runs from its address to the server's answer and back to the
// screen, over a real database on disk. Only the transport, the realtime
// source and the platform plugins (file picker, clipboard) are faked.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    show FlutterSecureStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import 'package:tentura/consts.dart';
import 'package:tentura/data/database/database.dart' show Database;
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/auth/domain/port/auth_local_repository_port.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/contacts/data/repository/contacts_repository.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../support/constellation_field_wire_fixture.dart';
import '../support/field_journey.dart';
import '../support/field_search_wire.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';

const _en = Locale('en');
const _ru = Locale('ru');

const _anna = 'PHanna0000001';
const _annaName = 'Anna Kim';
const _note = 'Met at the climbing hall';
const _inviteCode = 'I123456789abc';

const _lena = Profile(id: 'Ulena00000001', displayName: 'Lena Smit');
const _lenaPrivately = 'Neighbour Lenochka';

const _neighbours = 'Tneighbours01';
const _tagNames = {_neighbours: 'Neighbours', 'Tclimbers0001': 'Climbers'};

final _ignored = {
  _en: 'Capability columns are no longer used and were ignored.',
  _ru: 'Столбцы с навыками больше не используются и пропущены.',
};

/// Labels the server still holds from the time contacts had capabilities.
const _oldLabels = ['transport', 'storage'];

const _mixedCsv =
    'Name,Capabilities,E-mail 1 - Value,Phone 1 - Value\n'
    'Anna Kim,"transport, storage",anna@example.test,+15551234567\n';
const _annaRow = {
  'name': _annaName,
  'emails': ['anna@example.test'],
  'phones': ['+15551234567'],
};

/// Writes that no contact flow makes by itself, or at all.
const _statementsAndLabels = {
  'statementSubmit',
  'inviteSeedPromptAnswer',
  'phantomCapabilityLabelsSet',
  'capabilityPrivateLabelSet',
  'capabilitySetViewerVisible',
};
final _aboutCapabilities = RegExp(
  'capabilit|skill|навык|способност',
  caseSensitive: false,
);
const _invites = {'phantomInviteEnsure', 'phantomInviteRotate'};

typedef _Sent = ({
  String operation,
  String field,
  bool isMutation,
  Map<String, dynamic> variables,
});

/// The server's private people, names, tags and notes of [accountA].
class _Server {
  _Server(this._app) {
    _app.peer.people[_lena.id] = _lena;
    registered[maria.id] = maria.displayName;
    _app.peer.surroundings.addAll({
      'myContacts': (String account) {
        if (namesUnreachable) throw http.ClientException('No route to host');
        return [
          for (final MapEntry(:key, :value) in {
            // The app of the harness waits for this name.
            'Ucontact00001': 'A contact',
            ...?names[account],
          }.entries)
            {
              'subjectId': key,
              'contactName': value,
              'updatedAt': '2026-12-20T12:00:00Z',
            },
        ];
      },
      'myEffectiveLimits': {
        '__typename': 'EffectiveLimits',
        'activePhantomCap': 200,
        'contactCheckDaily': 200,
      },
      'personTags': [
        for (final (index, MapEntry(:key, :value)) in _tagNames.entries.indexed)
          {
            '__typename': 'v2_PersonTag',
            'id': key,
            'name': value,
            'glyph': value[0],
            'color': index,
            'ord': index,
            'count': 0,
            'countOffField': 0,
          },
      ],
      'personTagMemberships': (String _) => [
        for (final tag in _tagNames.keys)
          {
            '__typename': 'v2_PersonTagMembers',
            'tagId': tag,
            'personIds': [
              for (final MapEntry(:key, :value) in tags.entries)
                if (value.contains(tag)) key,
            ],
            'inherited': <Object?>[],
          },
      ],
      'personTagsOf': (PeerRequest request) => {
        '__typename': 'v2_PersonTagsOf',
        'own': [...?tags[request.variables['personId']]],
        'auto': <Object?>[],
      },
      'personTagMembersApply': (PeerRequest request) {
        for (final op
            in (request.variables['ops'] as List)
                .cast<Map<String, dynamic>>()) {
          final own = tags[op['personId'] as String] ??= {};
          op['op'] == 'add'
              ? own.add('${op['tagId']}')
              : own.remove(op['tagId']);
        }
        return true;
      },
      'personNote': (PeerRequest request) => [
        ?notes[request.variables['subjectUserId'] ??
            request.variables['subjectPhantomId']],
      ],
      'personNoteUpsert': (PeerRequest request) {
        final id =
            (request.variables['subjectUserId'] ??
                    request.variables['subjectPhantomId'])!
                as String;
        notes[id] = _noteSection(request.variables['body'] as String);
        return true;
      },
      'phantomCapabilityLabels': _oldLabels,
      'phantomCapabilityLabelsSet': true,
      'phantomCreate': (PeerRequest request) =>
          _add(request.variables['name'] as String),
      'phantomCreateBatch': (PeerRequest request) {
        if (importFails) throw http.ClientException('Connection reset by peer');
        return {
          '__typename': 'PhantomImportResult',
          'created': [
            for (final (index, row)
                in (request.variables['rows'] as List)
                    .cast<Map<String, dynamic>>()
                    .indexed)
              {
                '__typename': 'PhantomImportCreated',
                'rowIndex': index,
                'id': _add(row['name'] as String),
                'alreadyOnTentura': false,
              },
          ],
          'existing': <Object?>[],
          'refused': <Object?>[],
        };
      },
      'phantomUpdate': (PeerRequest request) {
        people[request.variables['id'] as String] =
            request.variables['name'] as String;
        return true;
      },
      'phantomDelete': (PeerRequest request) =>
          people.remove(request.variables['id']) != null,
      'phantomInviteEnsure': _inviteCode,
      'phantomLink': (PeerRequest request) {
        join(
          request.variables['phantomId'] as String,
          request.variables['userId'] as String,
        );
        return true;
      },
      // The labels of a joined contact, as a server of that time copied them.
      'personCapabilityCues': {
        '__typename': 'v2_v2_PersonCapabilityCuesPayload',
        'privateLabels': _oldLabels,
        'forwardReasonsByMe': <Object?>[],
        'commitRoles': <Object?>[],
        'closeAckByMe': <Object?>[],
        'closeAckAboutMe': <Object?>[],
        'viewerVisible': <Object?>[],
      },
    });
  }

  final StatementApp _app;

  /// People without an account, by ID.
  final people = <String, String>{};

  /// Registered people on the map of every account.
  final registered = <String, String>{};
  final names = <String, Map<String, String>>{accountA.id: {}};
  final tags = <String, Set<String>>{};
  final notes = <String, Map<String, Object?>>{};

  bool namesUnreachable = false;
  bool importFails = false;

  /// The device has no connection at all.
  bool offline = false;

  /// Every GraphQL request the client sent.
  final sent = <_Sent>[];

  /// How often the test pressed an invite action.
  int invitesPressed = 0;

  void addAnna() {
    people[_anna] = _annaName;
    tags[_anna] = {_neighbours};
    notes[_anna] = _noteSection(_note);
  }

  static Map<String, Object?> _noteSection(
    String body, {
    String? from,
    String? fromName,
  }) => {
    '__typename': 'PersonNoteSection',
    'body': body,
    'subjectPhantomId': from,
    'phantomName': fromName,
  };

  String _add(String name) {
    final id = 'PHadded00000${people.length + 1}';
    people[id] = name;
    return id;
  }

  /// [phantom] turns out to be the registered [user]: the owner's name, tags
  /// and note move over.
  void join(String phantom, String user) {
    final name = people.remove(phantom)!;
    registered[user] ??= _app.peer.people[user]!.displayName;
    names[accountA.id]![user] = name;
    if (tags.remove(phantom) case final own?) tags[user] = own;
    if (notes.remove(phantom) case final note?) {
      notes[user] = _noteSection(
        note['body']! as String,
        from: phantom,
        fromName: name,
      );
    }
  }

  /// Serves this state through the Field of [field] and records requests.
  void attach(FieldSearchServer field) {
    final inner = _app.peer.intercept!;
    _app.peer.intercept = (request) {
      if (offline) throw http.ClientException('Network is unreachable');
      _record(request);
      final own = (request.headers['authorization'] ?? '').endsWith(
        accountA.id,
      );
      field
        ..contacts = registered
        ..parts['phantoms'] = [
          if (own)
            for (final MapEntry(key: id, value: name) in people.entries)
              constellationPhantomWire(
                id,
                name,
                now: DateTime.utc(2026, 12, 20, 12),
                tags: [...?tags[id]],
              ),
        ];
      return inner(request);
    };
  }

  void _record(http.Request request) {
    if (!request.url.path.endsWith('/graphql') || request.body.isEmpty) return;
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final operation = parseString(body['query'] as String).definitions
        .whereType<OperationDefinitionNode>()
        .singleWhere((op) => op.name?.value == body['operationName']);
    for (final field
        in operation.selectionSet.selections.whereType<FieldNode>()) {
      if (field.name.value == '__typename') continue;
      sent.add((
        operation: body['operationName'] as String,
        field: field.name.value,
        isMutation: operation.type == OperationType.mutation,
        variables: (body['variables'] as Map<String, dynamic>?) ?? const {},
      ));
    }
  }

  List<Map<String, dynamic>> variablesOf(String operation) => [
    for (final request in sent)
      if (request.operation == operation) request.variables,
  ];

  List<String> get _mutations => [
    for (final request in sent)
      if (request.isMutation) request.field,
  ];

  /// What holds for every contact flow, whatever else it does.
  void expectNothingPrivateOrAutomatic() {
    expect(
      sent.where((request) => request.field.startsWith('phantomCapability')),
      isEmpty,
      reason: 'Old labels are neither read nor written',
    );
    expect(_mutations.where(_statementsAndLabels.contains), isEmpty);
    expect(
      _mutations.where(_invites.contains),
      List.filled(invitesPressed, 'phantomInviteEnsure'),
      reason: 'Only a pressed invite action makes an invitation',
    );
    final word = RegExp('capabilit|slug|label', caseSensitive: false);
    for (final request in sent) {
      final variables = jsonEncode(request.variables);
      expect(variables, isNot(contains('transport')), reason: '$request');
      expect(variables, isNot(contains('storage')), reason: '$request');
      if (request.isMutation) {
        expect(_keysOf(request.variables).where(word.hasMatch), isEmpty);
      }
    }
  }
}

Iterable<String> _keysOf(Object? value) sync* {
  if (value is List) {
    for (final item in value) {
      yield* _keysOf(item);
    }
  } else if (value is Map) {
    for (final MapEntry(:key, :value) in value.entries) {
      yield '$key';
      yield* _keysOf(value);
    }
  }
}

/// The owner of the contacts.
class _Owner {
  _Owner(this.field, this.server, this.picker, this.clipboard, this.locale)
    : l10n = lookupL10n(locale);

  final FieldJourney field;
  final _Server server;
  final _ContactPicker picker;
  final List<String> clipboard;
  final Locale locale;
  final L10n l10n;

  WidgetTester get tester => field.tester;
  StatementApp get app => field.app;

  static final _anyWidget = find.byWidgetPredicate((_) => true);
  static final panel = find.byType(PhantomContextPanel);
  Finder inPanel(String text) =>
      find.descendant(of: panel, matching: find.text(text));

  String get ignored => _ignored[locale]!;

  Future<void> press(Finder target) async {
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await app.settle(rounds: 2);
    expect(target.hitTestable(), findsOneWidget);
    await tester.tap(target);
    await app.settle();
  }

  /// Waits for a read of the Field, of which there is one in two seconds by
  /// the clock on the wall.
  Future<void> eventually(String what, bool Function() condition) async {
    for (var i = 0; i < 600 && !condition(); i++) {
      await app.settle(rounds: 1);
    }
    expect(condition(), isTrue, reason: 'Never happened: $what');
  }

  Finder listRow(String id) =>
      find.byKey(Key('constellation.text.phantom.$id'));

  Future<void> openInList(String id) async {
    if (field.isMap) await field.showList();
    await eventually(
      '$id is in the list',
      () => listRow(id).evaluate().isNotEmpty,
    );
    await tester.ensureVisible(listRow(id));
    await app.settle(rounds: 1);
    await tester.tap(
      find.descendant(of: listRow(id), matching: find.byType(RichText)).first,
    );
    await eventually('the panel opens', () => panel.evaluate().isNotEmpty);
    await app.settle();
  }

  /// The open panel has everything it had except the capabilities.
  void expectPanel({
    String name = _annaName,
    String? tag = 'Neighbours',
    String? note = _note,
  }) {
    expect(inPanel(name), findsOneWidget);
    if (tag != null) expect(inPanel(tag), findsOneWidget);
    expect(inPanel(l10n.personNoteLabel), findsOneWidget);
    if (note != null) expect(inPanel(note), findsOneWidget);
    for (final action in [
      l10n.renameContactMenuItem,
      l10n.personCreateCopyInvite,
      l10n.personAttachRequest,
      l10n.personPanelLinkExisting,
      l10n.personPanelRemove,
    ]) {
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.ancestor(
                of: inPanel(action),
                matching: find.bySubtype<ButtonStyleButton>(),
              ),
            )
            .onPressed,
        isNotNull,
        reason: action,
      );
    }
    expectNoCapabilities();
    expectNoCapabilityControl(
      find.descendant(of: panel, matching: _anyWidget),
    );
  }

  /// None of the widgets of [scope] is about capabilities, whatever it is called and
  /// whichever capabilities it is about. The Field around it may have
  /// capabilities of Requests, so this is not asked of the whole page.
  void expectNoCapabilityControl(Finder scope) {
    final widgets = tester.widgetList(scope).toList();
    final texts = textsOfWidgets(widgets);
    expect(texts, isNotEmpty);
    expect(
      texts.where(_aboutCapabilities.hasMatch),
      isEmpty,
      reason: 'No text, tooltip or spoken label is about capabilities',
    );
    // Chip sets, chips, group sections, glyphs and requirement tags.
    expect(
      {
        for (final widget in widgets)
          if ('${widget.runtimeType}'.contains('Capabilit')) widget.runtimeType,
      },
      isEmpty,
      reason: 'No capability widget is shown',
    );
  }

  /// The Add person sheet, on any of its steps.
  void expectNoCapabilitiesInAddPerson() {
    expectNoCapabilities();
    // From its Close button to the whole sheet. Asking every widget for its
    // route would make all of them depend on it.
    final page = ModalRoute.of(
      onTopRoute(find.byTooltip(l10n.buttonClose)).evaluate().single,
    )!.subtreeContext;
    expectNoCapabilityControl(
      find.descendant(
        of: find.byElementPredicate((element) => element == page),
        matching: _anyWidget,
      ),
    );
  }

  /// Nothing on the page offers, names or shows a capability.
  void expectNoCapabilities() {
    final texts = textsAnywhere(tester);
    for (final gone in [
      'Capability tags',
      'Теги навыков',
      l10n.capabilityTagTransport,
      l10n.capabilityTagStorage,
      ..._oldLabels,
    ]) {
      expect(texts, isNot(contains(gone)));
    }
    expect(inPanel(l10n.buttonEdit), findsNothing);
    for (final slug in [..._oldLabels, 'tools']) {
      expect(
        find.byKey(TestIds.key(TestIds.capabilityChip(slug))),
        findsNothing,
      );
    }
  }

  // ---------------------------------------------------------------- import

  Future<void> openAddPerson() async {
    // A narrow bar keeps it among the other actions.
    final create = find.byKey(const Key('constellation.app_bar.create_here'));
    if (create.evaluate().isNotEmpty) {
      await press(create);
    } else {
      await press(find.byKey(const Key('constellation.app_bar.more')));
      await press(
        find.byKey(const Key('constellation.app_bar.more.createHere')),
      );
    }
    await press(
      find.descendant(
        of: find.bySubtype<PopupMenuItem<Object?>>(),
        matching: find.text(l10n.personCreateAction),
      ),
    );
    expect(find.text(l10n.personCreateTitle), findsOneWidget);
  }

  /// Picks [file] in the open Add person sheet.
  Future<void> pickFile(_ContactFile file) async {
    picker.file = file;
    await press(
      find.widgetWithText(TextButton, l10n.personCreateImportContacts),
    );
    expect(find.text(l10n.contactImportEntry), findsOneWidget);
  }

  Finder get importButton =>
      find.widgetWithText(FilledButton, l10n.contactImportAction);

  /// The page of the import, above everything else.
  Finder inImport(String text) => onTopRoute(find.text(text));

  Future<void> tick(String name) => press(
    find.byWidgetPredicate(
      (widget) => widget is Checkbox && widget.semanticLabel == name,
    ),
  );

  Future<void> closeSheet() async {
    await press(onTopRoute(find.byTooltip(l10n.buttonClose)));
  }

  /// Leaves the sheets that lie over the Field.
  Future<void> leaveSheets() async {
    for (var i = 0; i < 3; i++) {
      if (find.text(l10n.personCreateTitle).evaluate().isEmpty) return;
      await closeSheet();
    }
  }

  // ----------------------------------------------------------------- claim

  /// The server tells this device that the contacts of the account changed.
  Future<void> hearAboutContacts() async {
    for (final (kind, id) in [
      (RealtimeEntityKind.contact, _lena.id),
      (RealtimeEntityKind.personTag, _neighbours),
      (RealtimeEntityKind.phantom, _anna),
      (RealtimeEntityKind.constellationField, accountA.id),
    ]) {
      app.realtime.emitChange(
        RealtimeEntityChange(
          kind: kind,
          aggregateId: id,
          actorUserId: accountA.id,
          operation: RealtimeOperation.update,
          source: RealtimeChangeSource.serverInvalidation,
        ),
      );
    }
    await app.settle();
  }

  /// Lena took the place of Anna, with all the owner had written down.
  Future<void> expectJoined() async {
    await eventually(
      'the private entry leaves the list',
      () => listRow(_anna).evaluate().isEmpty && panel.evaluate().isEmpty,
    );
    final row = find.byKey(
      const Key('constellation.text.person_row.Ulena00000001'),
    );
    await eventually(
      'the registered person has the private name',
      () => find
          .descendant(of: row, matching: find.text(_annaName))
          .evaluate()
          .isNotEmpty,
    );
    await field.tapListRow(FieldItem.person, _lena.id);
    final joined = previewOf(FieldItem.person);
    Finder shown(String text) =>
        find.descendant(of: joined, matching: find.text(text));
    expect(shown(_annaName), findsOneWidget);
    expect(shown('Neighbours'), findsOneWidget);
    expect(shown(_note), findsOneWidget, reason: 'Word for word');
    expect(server.variablesOf('PersonNoteUpsert'), isEmpty);
    expectNoCapabilities();
  }
}

/// Declares a test in the app of an account whose private people [arrange]
/// puts on the server. Every such test also proves that its flow sent no
/// label, no statement and no invitation that nobody asked for, and left no
/// capability on the device.
void _ownerTest(
  String description,
  Future<void> Function(_Owner owner) body, {
  void Function(_Server server)? arrange,
  void Function(StatementApp app)? device,
  Locale locale = _en,
  Size window = tallPhone,
  String path = kPathConstellation,
}) {
  late _Server server;
  fieldTest(
    description,
    locale: locale,
    window: window,
    path: path,
    before: (app) {
      device?.call(app);
      server = _Server(app);
      arrange?.call(server);
    },
    arrange: (field) => server.attach(field),
    (field) async {
      final picker = _ContactPicker();
      final previous = FilePickerPlatform.instance;
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = previous);
      final clipboard = <String>[];
      final messenger = field.tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final owner = _Owner(field, server, picker, clipboard, locale);
      await body(owner);
      server.expectNothingPrivateOrAutomatic();
      await _expectNoCapabilityStored(owner);
    },
  );
}

void main() {
  group('Somebody who is not on Tentura yet', () {
    _ownerTest(
      'is edited from the Field without capabilities, and every other action works',
      arrange: (server) {
        server
          ..addAnna()
          ..registered[_lena.id] = _lena.displayName;
      },
      (owner) async {
        final (:l10n, :server) = (l10n: owner.l10n, server: owner.server);
        await owner.openInList(_anna);
        owner.expectPanel();

        await owner.press(owner.inPanel(l10n.renameContactMenuItem));
        await owner.tester.enterText(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(EditableText),
          ),
          'Anna Petrova',
        );
        await owner.press(find.widgetWithText(FilledButton, l10n.buttonSave));
        final update = server.variablesOf('PhantomUpdate').single;
        expect(update['emoji'], isNull);
        expect(
          {...update}..remove('emoji'),
          {'id': _anna, 'name': 'Anna Petrova'},
        );
        await owner.eventually(
          'the new name is shown',
          () => owner.inPanel('Anna Petrova').evaluate().isNotEmpty,
        );
        owner.expectPanel(name: 'Anna Petrova');

        await owner.press(owner.inPanel(l10n.personAttachRequest));
        expect(find.text(l10n.personNoForwardableRequests), findsOneWidget);
        await owner.app.goBack();

        await owner.press(owner.inPanel(l10n.personPanelLinkExisting));
        expect(find.text(l10n.personPanelPickExisting), findsOneWidget);
        await owner.app.goBack();

        await owner.press(owner.inPanel(l10n.personPanelRemove));
        await owner.press(find.widgetWithText(FilledButton, l10n.buttonRemove));
        expect(server.variablesOf('PhantomDelete'), [
          {'id': _anna},
        ]);
      },
    );

    _ownerTest(
      'is edited from the People page without capabilities',
      path: kPathNetwork,
      arrange: (server) => server.addAnna(),
      (owner) async {
        await owner.eventually(
          'the person is listed',
          () => find.text(_annaName).evaluate().isNotEmpty,
        );
        await owner.press(find.text(_annaName));
        await owner.eventually(
          'their sheet opens',
          () => _Owner.panel.evaluate().isNotEmpty,
        );
        await owner.app.settle();
        owner.expectPanel();
      },
    );

    _ownerTest(
      'is invited only by the invite action, which copies the link',
      arrange: (server) => server.addAnna(),
      (owner) async {
        await owner.openInList(_anna);
        owner.expectPanel();
        expect(owner.server.variablesOf('PhantomInviteEnsure'), isEmpty);

        owner.server.invitesPressed++;
        await owner.press(owner.inPanel(owner.l10n.personCreateCopyInvite));

        expect(owner.server.variablesOf('PhantomInviteEnsure'), [
          {'id': _anna},
        ]);
        expect(owner.clipboard, [contains(_inviteCode)]);
      },
    );

    _ownerTest(
      'is added with a name, a tag and a note, and no capabilities',
      (owner) async {
        final (:l10n, :server, :tester) = (
          l10n: owner.l10n,
          server: owner.server,
          tester: owner.tester,
        );
        await owner.openAddPerson();
        owner.expectNoCapabilitiesInAddPerson();
        await tester.enterText(
          find.widgetWithText(TextField, l10n.personCreateName),
          _annaName,
        );
        await owner.press(find.widgetWithText(FilterChip, 'Neighbours'));
        await owner.press(
          find.widgetWithText(TextButton, l10n.personCreateNote),
        );
        await tester.enterText(
          find.widgetWithText(TextField, l10n.personNoteLabel),
          _note,
        );
        await owner.app.settle();
        owner.expectNoCapabilitiesInAddPerson();
        await owner.press(
          find.widgetWithText(FilledButton, l10n.personCreateAddToMap),
        );
        owner.expectNoCapabilitiesInAddPerson();

        final create = server.variablesOf('PhantomCreate').single;
        expect(
          {'name', 'emoji', 'position'},
          containsAll(create.keys),
          reason: 'Nothing else is sent',
        );
        expect(create['name'], _annaName);
        expect(create['emoji'], isNull);
        expect(create['position'], isA<Map<String, dynamic>>());
        final id = server.people.keys.single;
        expect(server.variablesOf('PersonTagMembersApply').single['ops'], [
          allOf(
            containsPair('tagId', _neighbours),
            containsPair('personId', id),
            containsPair('op', 'add'),
          ),
        ]);
        final note = server.variablesOf('PersonNoteUpsert').single;
        expect(note['subjectPhantomId'], id);
        expect(note['body'], _note);

        await owner.press(find.text(l10n.personCreateNotNow));
        await owner.openInList(id);
        owner.expectPanel();
      },
    );

    for (final locale in [_en, _ru]) {
      _ownerTest(
        'has a panel that fits a 375 by 667 phone in ${locale.languageCode}',
        locale: locale,
        window: smallPhone,
        arrange: (server) => server.addAnna(),
        (owner) async {
          await owner.openInList(_anna);
          expect(
            MediaQuery.sizeOf(owner.tester.element(_Owner.panel)),
            smallPhone,
          );
          owner.expectPanel();
          for (final text in [
            'Neighbours',
            _note,
            owner.l10n.renameContactMenuItem,
            owner.l10n.personCreateCopyInvite,
            owner.l10n.personPanelRemove,
          ]) {
            await owner.tester.ensureVisible(owner.inPanel(text));
            await owner.app.settle(rounds: 1);
            expect(
              owner.inPanel(text).hitTestable(),
              findsOneWidget,
              reason: text,
            );
          }
          expect(owner.tester.takeException(), isNull);
        },
      );
    }
  });

  group('A contact file', () {
    _ownerTest(
      'with a capability column says so, and sends only names, emails and phones',
      arrange: (server) => server.addAnna(),
      (owner) async {
        await owner.openAddPerson();
        await owner.pickFile(
          _csv('$_mixedCsv${'Boris Lane,tools,boris@example.test,\n'}'),
        );
        expect(owner.inImport(owner.ignored), findsOneWidget);
        for (final text in ['anna@example.test', '+15551234567']) {
          expect(owner.inImport(text), findsOneWidget);
        }
        final shown = textsAnywhere(owner.tester).join('\n').toLowerCase();
        for (final label in _oldLabels) {
          expect(shown, isNot(contains(label)));
        }
        expect(owner.server.variablesOf('PhantomCreateBatch'), isEmpty);

        await owner.tick(_annaName);
        await owner.press(owner.importButton);

        final batch = owner.server.variablesOf('PhantomCreateBatch').single;
        expect(batch['rows'], [_annaRow]);
        expect(batch['clientOpId'], isNotEmpty);
        await owner.leaveSheets();

        // The people of before keep what was written down about them.
        final added = owner.server.people.keys.last;
        expect(added, isNot(_anna));
        await owner.openInList(added);
        owner.expectPanel(tag: null, note: null);
        await owner.openInList(_anna);
        owner.expectPanel();
      },
    );

    for (final locale in [_en, _ru]) {
      _ownerTest(
        'explains a capability column, however it is written, and no other column in ${locale.languageCode}',
        locale: locale,
        (owner) async {
          const row = 'Anna Kim,transport,anna@example.test\n';
          final explained = {
            for (final header in [
              'Capability',
              'Capabilities',
              'Capability tags',
              '  cApAbIlItY TAGS ',
              'CAPABILITIES',
              '"Capabilities"',
            ])
              'column [$header]': (
                _csv('Name,$header,E-mail 1 - Value\n$row'),
                true,
              ),
            'the last column': (
              _csv('Name,E-mail 1 - Value,capability\nAnna Kim,a@b.test,x\n'),
              true,
            ),
            'two columns': (
              _csv('Name,Capability,Capabilities\nAnna Kim,x,y\n'),
              true,
            ),
            'the first column of a file with a byte order mark': (
              _csv('\uFEFFCapabilities,Name\nx,Anna Kim\n'),
              true,
            ),
            'a column that is only named alike': (
              _csv('Name,Capability notes,My capabilities\nAnna Kim,x,y\n'),
              false,
            ),
            'plain columns': (
              _csv('Name,E-mail 1 - Value\nAnna Kim,a@b.test\n'),
              false,
            ),
            'Labels and Notes': (
              _csv('Name,Labels,Notes\nAnna Kim,Capabilities,Capability\n'),
              false,
            ),
            'a person with that name': (
              _csv('Name,E-mail 1 - Value\nCapabilities,a@b.test\n'),
              false,
            ),
            'a vCard': (
              _ContactFile(
                'contacts.vcf',
                'BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Anna Kim\r\n'
                    'CATEGORIES:Capabilities\r\nNOTE:Capability tags\r\n'
                    'EMAIL:anna@example.test\r\nEND:VCARD\r\n',
              ),
              false,
            ),
          };
          await owner.openAddPerson();
          final wrong = <String>[];
          for (final MapEntry(key: what, value: (file, says))
              in explained.entries) {
            await owner.pickFile(file);
            if (owner.inImport(owner.ignored).evaluate().length !=
                (says ? 1 : 0)) {
              wrong.add(what);
            }
            await owner.closeSheet();
          }
          expect(wrong, isEmpty, reason: 'Explained when needed, only then');
          await owner.leaveSheets();
        },
      );

      _ownerTest(
        'with a capability column is imported on a 375 by 667 phone in ${locale.languageCode}',
        locale: locale,
        window: smallPhone,
        (owner) async {
          await owner.openAddPerson();
          await owner.pickFile(_csv(_mixedCsv));
          final message = owner.inImport(owner.ignored);
          expect(message, findsOneWidget);
          await owner.tester.ensureVisible(message);
          await owner.app.settle(rounds: 1);
          expect(message.hitTestable(), findsOneWidget);
          expect(owner.tester.takeException(), isNull);

          await owner.tick(_annaName);
          await owner.press(owner.importButton);
          expect(
            owner.server.variablesOf('PhantomCreateBatch').single['rows'],
            [_annaRow],
          );
          expect(owner.tester.takeException(), isNull);
          await owner.leaveSheets();
        },
      );
    }
  });

  group('What an earlier version left on this device', () {
    _ownerTest(
      'names people while the server cannot be reached',
      arrange: (server) {
        server
          ..registered[_lena.id] = _lena.displayName
          ..namesUnreachable = true;
      },
      device: (app) => app.restoreDevice = _restoreOldDatabase,
      (owner) async {
        await owner.field.showList();
        expect(find.text(_lenaPrivately), findsOneWidget);
        expect(find.text(_lena.displayName), findsNothing);

        owner.server.offline = true;
        await owner.field.tapListRow(FieldItem.person, _lena.id);
        expect(
          find.descendant(
            of: previewOf(FieldItem.person),
            matching: find.text(_lenaPrivately),
          ),
          findsOneWidget,
        );
        owner.server.offline = false;
      },
    );

    _ownerTest(
      'names people and resumes an unfinished import once, and capabilities are never stored',
      arrange: (server) {
        server
          ..registered[_lena.id] = _lena.displayName
          ..namesUnreachable = true;
      },
      device: (app) => app.restoreDevice = _restoreOldDatabase,
      (owner) async {
        await owner.field.showList();
        expect(find.text(_lenaPrivately), findsOneWidget);
        const saved = 'import-of-the-earlier-version';
        final key = _pendingImportKey(accountA.id, _annaRow);
        final preferences = await SharedPreferences.getInstance();
        await preferences.setStringList(key, [
          saved,
          DateTime.now()
              .toUtc()
              .subtract(const Duration(hours: 1))
              .toIso8601String(),
        ]);

        await owner.openAddPerson();
        await owner.pickFile(_csv(_mixedCsv));
        expect(owner.inImport(owner.ignored), findsOneWidget);
        await owner.tick(_annaName);
        owner.server.importFails = true;
        await owner.press(owner.importButton);
        expect(find.text(owner.l10n.contactImportFailed), findsOneWidget);
        expect(preferences.getStringList(key)?.first, saved);
        await _expectNoCapabilityStored(owner);

        owner.server.importFails = false;
        await owner.press(owner.importButton);
        expect(
          {
            for (final batch in owner.server.variablesOf('PhantomCreateBatch'))
              batch['clientOpId'],
          },
          {saved},
        );
        expect(owner.server.people.values, [_annaName]);
        expect(
          preferences.getKeys().where(
            (key) => key.startsWith('contact_import'),
          ),
          isEmpty,
        );
        await owner.leaveSheets();
      },
    );
  });

  group('A private contact who is on Tentura now', () {
    _ownerTest(
      'keeps the private name, tags and note when the owner links them',
      arrange: (server) => server
        ..addAnna()
        ..registered[_lena.id] = _lena.displayName,
      (owner) async {
        await owner.openInList(_anna);
        owner.expectPanel();
        await owner.press(owner.inPanel(owner.l10n.personPanelLinkExisting));
        await owner.press(
          onTopRoute(find.widgetWithText(ListTile, _lena.displayName)),
        );
        expect(owner.server.variablesOf('PhantomLink'), [
          {'phantomId': _anna, 'userId': _lena.id},
        ]);
        await owner.hearAboutContacts();
        await owner.expectJoined();
      },
    );

    _ownerTest(
      'keeps the private name, tags and note when the server reports that they joined',
      arrange: (server) => server.addAnna(),
      (owner) async {
        await owner.openInList(_anna);
        owner.expectPanel();
        owner.server.join(_anna, _lena.id);
        await owner.hearAboutContacts();
        await owner.expectJoined();
      },
    );
  });

  group('Private names on this device', () {
    void arrange(_Server server) => server
      ..registered[_lena.id] = _lena.displayName
      ..names[accountA.id]![_lena.id] = _lenaPrivately
      ..names[accountB.id] = {maria.id: 'Aunt Masha'};

    _ownerTest(
      'are gone after signing out, also for the next account',
      arrange: arrange,
      (owner) async {
        await owner.field.showList();
        expect(find.text(_lenaPrivately), findsOneWidget);

        await owner.app.signOut();
        expect(GetIt.I<ContactNameStore>().all, isEmpty);
        expect(find.text(_lenaPrivately), findsNothing);

        await owner.app.switchTo(accountB);
        await owner.app.followLink(kPathConstellation);
        await owner.eventually(
          'the names of the next account are loaded',
          () => GetIt.I<ContactNameStore>().nameOf(maria.id) == 'Aunt Masha',
        );
        await owner.press(
          find.descendant(
            of: find.byKey(const Key('constellation.app_bar.view_mode')),
            matching: find.byIcon(Icons.view_list_outlined),
          ),
        );
        await owner.eventually(
          'the next account sees the same person',
          () => find.text(_lena.displayName).evaluate().isNotEmpty,
        );
        expect(GetIt.I<ContactNameStore>().nameOf(_lena.id), isNull);
        expect(
          textsAnywhere(owner.tester).join('\n'),
          isNot(contains(_lenaPrivately)),
        );
      },
    );

    _ownerTest(
      'are deleted with their account and stay for the others',
      arrange: arrange,
      (owner) async {
        // Signing in keeps one account, so the other one is put beside it.
        await owner.app.valueOf(() async {
          await GetIt.I<AuthLocalRepositoryPort>().addSessionAccount(
            accountB.id,
          );
          await GetIt.I<ContactsRepository>().replaceCache(
            accountId: accountB.id,
            names: {maria.id: 'Aunt Masha'},
          );
          return null;
        });
        Future<List<(Object?, Object?, Object?)>> stored() async => [
          for (final row in await _rowsOf(owner, 'contacts'))
            if (row['subject_id'] != 'Ucontact00001')
              (row['account_id'], row['subject_id'], row['contact_name']),
        ];
        final ofB = (accountB.id, maria.id, 'Aunt Masha');
        expect(
          await stored(),
          unorderedEquals([(accountA.id, _lena.id, _lenaPrivately), ofB]),
        );

        await owner.app.valueOf(() async {
          await GetIt.I<AuthCubit>().removeAccount(accountA.id);
          return null;
        });
        await owner.app.settle();
        expect(await stored(), [ofB]);
      },
    );
  });

  group('The client', () {
    test('has no private capabilities of contacts left', () {
      final operation = RegExp(
        'phantom_?capabilit',
        caseSensitive: false,
      );
      // The server keeps the operations, so its schema still names them.
      const schema = {
        'lib/data/gql/schema.graphql',
        'lib/data/gql/_g/schema.ast.gql.dart',
      };
      expect(
        [
          for (final file in Directory('lib').listSync(recursive: true))
            if (file is File &&
                !schema.contains(file.path) &&
                (file.path.endsWith('.dart') || file.path.endsWith('.graphql')))
              if (operation.hasMatch(file.path) ||
                  operation.hasMatch(file.readAsStringSync()))
                file.path,
        ],
        isEmpty,
        reason: 'No document, generated code or method for the old labels',
      );
      expect(
        File('lib/app/di/phantom_actions.dart').readAsStringSync(),
        isNot(contains(RegExp('capabilit', caseSensitive: false))),
      );
      expect(
        File(
          'lib/domain/port/capability_repository_port.dart',
        ).readAsStringSync(),
        isNot(contains(RegExp('phantom', caseSensitive: false))),
      );
      for (final language in ['en', 'ru']) {
        final catalog =
            jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
                as Map<String, dynamic>;
        expect(
          catalog.keys.where((key) => key.contains('phantomCapability')),
          isEmpty,
        );
        expect(
          catalog.values,
          isNot(
            anyOf(
              contains(
                'Only you can see these tags while this person is not on Tentura.',
              ),
              contains(
                'Пока человека нет в Тентуре, эти теги видны только вам.',
              ),
            ),
          ),
        );
      }
    });

    test('still knows the unchanged schema of the server', () {
      expect(
        File('lib/data/gql/schema.graphql').readAsStringSync(),
        allOf(
          contains('phantomCapabilityLabels(phantomId: String!)'),
          contains('phantomCapabilityLabelsSet(phantomId: String!'),
        ),
      );
    });
  });
}

// ---------------------------------------------------------------- the device

/// The database of client version 5, as that version wrote it.
Future<void> _restoreOldDatabase(String path) async {
  FlutterSecureStorage.setMockInitialValues({
    'Auth:currentAccountId': accountA.id,
    'Auth:Session:${accountA.id}': '1',
  });
  final database = sqlite3.open('$path/$_databaseName.sqlite');
  try {
    database
      ..execute(_oldSchema)
      ..execute('PRAGMA user_version = 5')
      ..execute('INSERT INTO accounts (id) VALUES (?)', [accountA.id]);
    for (final (subject, name) in [
      ('Ucontact00001', 'A contact'),
      (_lena.id, _lenaPrivately),
    ]) {
      database.execute(
        'INSERT INTO contacts (account_id, subject_id, contact_name) '
        'VALUES (?, ?, ?)',
        [accountA.id, subject, name],
      );
    }
  } finally {
    database.close();
  }
}

const _databaseName = 'main_db';
const _oldSchema = '''
CREATE TABLE "accounts" ("id" TEXT NOT NULL, "display_name" TEXT NOT NULL DEFAULT '', "image_id" TEXT NOT NULL DEFAULT '', "blur_hash" TEXT NOT NULL DEFAULT '', "height" INTEGER NOT NULL DEFAULT 0, "width" INTEGER NOT NULL DEFAULT 0, "fcm_token_updated_at" TEXT NULL, PRIMARY KEY ("id")) WITHOUT ROWID;
CREATE TABLE "contacts" ("account_id" TEXT NOT NULL, "subject_id" TEXT NOT NULL, "contact_name" TEXT NOT NULL, "updated_at" TEXT NULL, PRIMARY KEY ("account_id", "subject_id")) WITHOUT ROWID;
CREATE TABLE "friends" ("subject_id" TEXT NOT NULL, "object_id" TEXT NOT NULL, "display_name" TEXT NOT NULL DEFAULT '', "image_id" TEXT NOT NULL DEFAULT '', "blur_hash" TEXT NOT NULL DEFAULT '', "height" INTEGER NOT NULL DEFAULT 0, "width" INTEGER NOT NULL DEFAULT 0, PRIMARY KEY ("subject_id", "object_id")) WITHOUT ROWID;
CREATE TABLE "settings" ("key" TEXT NOT NULL, "value_text" TEXT NULL, "value_int" INTEGER NULL, "value_bool" INTEGER NULL CHECK ("value_bool" IN (0, 1)), PRIMARY KEY ("key")) WITHOUT ROWID;
''';

/// Where the earlier version kept the ID of an unfinished import of [row].
String _pendingImportKey(String account, Map<String, Object> row) {
  final rows = jsonEncode([
    account,
    false,
    [
      row['name'],
      (row['emails']! as List).single,
      (row['phones']! as List).single,
    ],
  ]);
  return 'contact_import:${sha256.convert(utf8.encode(rows))}';
}

Future<List<Map<String, Object?>>> _rowsOf(_Owner owner, String table) async =>
    (await owner.app.valueOf(
          () async => [
            for (final row
                in await GetIt.I<Database>()
                    .customSelect('SELECT * FROM "$table"')
                    .get())
              row.data,
          ],
        ))!
        as List<Map<String, Object?>>;

/// The labels of the flows are nowhere on the device, and the records of
/// contacts and imports do not mention capabilities at all. Other features may
/// keep capabilities of their own.
Future<void> _expectNoCapabilityStored(_Owner owner) async {
  final tables = [
    for (final row in await _rowsOf(owner, 'sqlite_master'))
      if (row['type'] == 'table') row['name']! as String,
  ];
  expect(tables, contains('contacts'));
  final preferences = await SharedPreferences.getInstance();
  final ofContacts = [
    for (final row in await _rowsOf(owner, 'contacts')) '$row',
    for (final key in preferences.getKeys())
      if (key.startsWith('contact_import')) '$key ${preferences.get(key)}',
  ];
  expect(
    ofContacts.where((entry) => entry.toLowerCase().contains('capabilit')),
    isEmpty,
  );
  final stored = [
    for (final table in tables)
      for (final row in await _rowsOf(owner, table)) '$table $row',
    for (final key in preferences.getKeys()) '$key ${preferences.get(key)}',
    '${await owner.app.valueOf(SharedPreferencesAsync().getAll)}',
  ];
  expect(
    stored.where(
      (entry) => _oldLabels.any(entry.toLowerCase().contains),
    ),
    isEmpty,
  );
}

_ContactFile _csv(String text) => _ContactFile('contacts.csv', text);

final class _ContactFile extends PlatformFile {
  _ContactFile(this.name, String text) : _bytes = utf8.encode(text);

  @override
  final String name;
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

class _ContactPicker extends FilePickerPlatform {
  _ContactFile? file;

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
  }) async => [?file];
}
