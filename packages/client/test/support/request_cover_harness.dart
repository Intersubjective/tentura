// The Request and Post editors over the real router, cubits, repositories and
// GraphQL mappers, with a small server that remembers what it was sent, and
// the cover sheet as its user meets it: buttons by their spoken names, and the
// preview by what it draws.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/service/op_id_service.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/domain/use_case/beacon_create_case.dart';
import 'package:tentura/domain/use_case/beacon_hierarchy_case.dart';
import 'package:tentura/domain/use_case/post_bud_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon/data/repository/post_bud_repository.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/ui/test_ids.dart';

import '../domain/use_case/fake_beacon_hierarchy_ports.dart';
import '../features/beacon/copy_source_picker_test_support.dart'
    show pickerViewer, requestSource;
import '../features/beacon_create/copy_existing_action_test_support.dart';
import '../features/beacon_create/fake_beacon_ports.dart'
    show FakeBeaconImagePort, kTinyPng;
import 'cover_choices.dart';
import 'remote_wire_harness.dart';
import 'test_forward_case.dart';
import 'test_realtime_sync.dart';

ImagePicked coverPhoto([String name = 'cover.png']) =>
    ImagePicked(bytes: Uint8List.fromList(kTinyPng), fileName: name);

/// A server that keeps rows. Like the real one, it leaves an icon or color
/// alone when the save omits it, and clears it on an explicit null.
class CoverServer extends CopyEditorWire {
  CoverServer([List<Map<String, dynamic>> seed = const []])
    : rows = {for (final row in seed) row['id'] as String: row};

  final Map<String, Map<String, dynamic>> rows;
  final _childIdByCommand = <String, String>{};

  /// False: every stored photo answers 404.
  bool photosLoad = true;

  /// The next child create is carried out, but its answer never arrives.
  bool loseNextChildReply = false;

  int _created = 0;
  int _staged = 0;

  List<Map<String, dynamic>> sentTo(String operation) => [
    for (final call in calls(operation)) call.variables,
  ];

  /// Every icon or color save, in order.
  List<Map<String, dynamic>> get saves => [
    for (final call in sent)
      if (const {
        'BeaconCreate',
        'BeaconUpdateDraft',
        'BeaconUpdate',
        'BeaconChildCreate',
        'PostUpdateDraft',
        'PostBudFromPost',
      }.contains(call.operationName))
        call.variables,
  ];

  Map<String, dynamic> _draft(String title, {bool post = false}) {
    final id = 'Bcreated${(++_created).toString().padLeft(4, '0')}';
    return rows[id] = coverRow(
      id: id,
      title: title,
      description: '',
      post: post,
      status: BeaconStatus.draft,
    );
  }

  void _store(Map<String, dynamic> row, Map<String, dynamic> sent) {
    final place = sent['coordinates'] as Map<String, dynamic>?;
    row
      ..['title'] = sent['title'] ?? row['title']
      ..['description'] =
          sent['description'] ?? sent['body'] ?? row['description']
      ..['start_at'] = sent['startAt']
      ..['end_at'] = sent['endAt']
      ..['deadline_date'] = sent['deadlineDate']
      ..['lat'] = place?['lat']
      ..['long'] = place?['long']
      ..['address_label'] = sent['addressLabel'];
    _storeCover(row, sent);
  }

  void _storeCover(Map<String, dynamic> row, Map<String, dynamic> sent) {
    row
      ..['needs'] = sent['needs'] ?? ''
      ..['primary_need_slug'] = sent['primaryNeedSlug'];
    if (sent.containsKey('heroIconId')) {
      row['hero_icon_id'] = sent['heroIconId'];
    }
    if (sent.containsKey('heroColorId')) {
      row['hero_color_id'] = sent['heroColorId'];
    }
  }

  static Map<String, dynamic> _ref(Object? id) => {
    '__typename': 'v2_Beacon',
    'id': id,
  };

  @override
  Future<Map<String, dynamic>> respond(WireSent call) async {
    final sent = call.variables;
    final row = rows[sent['id']];
    switch (call.operationName) {
      case 'BeaconFetchById':
        return {
          'beacon_by_pk': jsonDecode(jsonEncode(row)),
          'blocked_request_author': <Object>[],
        };
      case 'BeaconCreate':
        final post = sent['kind'] == BeaconKind.post.value;
        final created = _draft('', post: post);
        _store(created, sent);
        return {'beaconCreate': _ref(created['id'])};
      case 'BeaconUpdateDraft':
        _store(row!, sent);
        return {'beaconUpdateDraft': _ref(row['id'])};
      case 'BeaconUpdate':
        _store(row!, sent);
        return {'beaconUpdate': _ref(row['id'])};
      case 'PostUpdateDraft':
        row!
          ..['description'] = sent['body']
          ..['forward_policy'] = sent['forwardPolicy']
          ..['post_lifetime_hours'] = sent['lifetimeHours'];
        _storeCover(row, sent);
        return {'postUpdateDraft': _ref(row['id'])};
      case 'PostDraftAttachmentAdd':
        final post = rows[sent['draftBeaconId']]!;
        final files = post['post_draft_attachments'] as List;
        final id = 'Aphoto0000${files.length}';
        files.add(postPhoto(id));
        return {'postDraftAttachmentAdd': id};
      case 'PostDraftAttachmentRemove':
        (rows[sent['draftBeaconId']]!['post_draft_attachments'] as List)
            .removeWhere((file) => (file as Map)['id'] == sent['attachmentId']);
        return {'postDraftAttachmentRemove': true};
      case 'BeaconFork':
        final copy = _draft('');
        final id = copy['id'];
        copy
          ..addAll(
            jsonDecode(jsonEncode(row)) as Map<String, dynamic>,
          )
          ..['id'] = id
          ..['status'] = BeaconStatus.draft.smallintValue;
        return {'beaconFork': _ref(id)};
      case 'BeaconChildCreate':
        final command = sent['clientCommandId'] as String;
        final known = _childIdByCommand[command];
        if (known == null) {
          final child = _draft('');
          _store(child, sent);
          _childIdByCommand[command] = child['id'] as String;
        }
        if (loseNextChildReply) {
          loseNextChildReply = false;
          throw http.ClientException('Connection closed before the reply');
        }
        final id = _childIdByCommand[command];
        return {
          'beaconChildCreate': {
            '__typename': 'v2_BeaconChildCreateResult',
            'outcome': known == null ? 'created' : 'replayed',
            'beaconId': id,
            'beacon': _ref(id),
          },
        };
      case 'PostBudInviteCandidates':
        return {'postBudInviteCandidates': <Object>[]};
      case 'PostBudFromPost':
        final budded = _draft('');
        _store(budded, sent);
        return {
          'beaconBudFromPost': {
            '__typename': 'v2_PostBudResult',
            'outcome': 'created',
            'childBeaconId': budded['id'],
            'invitees': <Object>[],
          },
        };
      case 'BeaconStageImage':
        return {
          'beaconStageImage': {
            '__typename': 'v2_BeaconStageImageResult',
            'imageId': 'Istaged00000${++_staged}',
            'beaconId': sent['id'],
          },
        };
      case 'BeaconSetMedia':
        final thumb = sent['coverThumbImageId'];
        row!
          ..['beacon_images'] = [
            for (final id in sent['imageIds'] as List? ?? const [])
              _attached(id as String),
          ]
          ..['cover_image_id'] = sent['coverImageId']
          ..['cover_thumb_image_id'] = thumb
          ..['cover_thumb_image'] = thumb == null
              ? null
              : _image(thumb as String)
          ..['cover_source'] = sent['coverSource'];
        return {
          'beaconSetMedia': {
            ..._ref(row['id']),
            'primaryNeedSlug': null,
            'coverImageId': sent['coverImageId'],
            'coverThumbImageId': thumb,
            'coverSource': sent['coverSource'],
          },
        };
    }
    return super.respond(call);
  }

  Future<http.Response> download(Uri uri) async => photosLoad
      ? http.Response.bytes(kTinyPng, 200)
      : http.Response('Not found', 404);
}

Map<String, dynamic> _image(String id) => {
  '__typename': 'image',
  'id': id,
  'hash': '',
  'height': 1,
  'width': 1,
  'author_id': pickerViewer,
  'created_at': '2026-10-30T12:00:00Z',
};

Map<String, dynamic> _attached(String id) => {
  '__typename': 'beacon_image',
  'image': _image(id),
};

/// A photo attached to a Post draft, as the server lists it.
Map<String, dynamic> postPhoto(String id) => {
  '__typename': 'post_draft_attachment',
  'id': id,
  'kind': 1,
  'file_name': '$id.png',
  'mime': 'image/png',
  'image': {
    '__typename': 'image',
    'id': 'I$id',
    'author_id': pickerViewer,
  },
};

/// A `beacon` row as the server answers it. [legacy] adds the categories and
/// symbol that older clients stored; [photo] is its only, selected, picture.
Map<String, dynamic> coverRow({
  required String id,
  String title = 'Mend the fence',
  String description = 'Two boards came loose.',
  BeaconStatus status = BeaconStatus.open,
  bool post = false,
  String? icon,
  String? color,
  bool legacy = false,
  bool symbolCover = false,
  String? photo,
}) => {
  ...requestSource(
    id,
    post ? '' : title,
    status: status,
    kind: post ? BeaconKind.post : BeaconKind.request,
  ),
  'description': description,
  'forward_policy': 1,
  'hero_icon_id': icon,
  'hero_color_id': color,
  'cover_source': symbolCover ? 1 : 0,
  'needs': legacy ? 'software,transport' : '',
  'primary_need_slug': legacy ? 'software' : null,
  if (post) 'post_lifetime_hours': 72,
  'cover_image_id': photo,
  'beacon_images': [if (photo != null) _attached(photo)],
};

/// Runs [verify] in the signed-in author's app against [server]. [picks] is
/// what the author's photo picker returns.
Future<void> withCoverEditor(
  WidgetTester tester,
  CoverServer server,
  Future<void> Function(RootRouter router) verify, {
  Locale locale = const Locale('en'),
  bool phone = false,
  List<ImagePicked> picks = const [],
}) => withCopyEditor(
  tester,
  server,
  verify,
  locale: locale,
  phone: phone,
  downloadFor: server.download,
  registerRemote: (remote, beacons) =>
      _registerEditorPorts(remote, beacons, picks),
);

void _registerEditorPorts(
  RemoteApiService remote,
  BeaconRepository beacons,
  List<ImagePicked> picks,
) {
  final getIt = GetIt.I..allowReassignment = true;
  final createCase = BeaconCreateCase(
    beacons,
    FakeBeaconImagePort(picked: picks),
    OpIdService(),
  );
  final buds = PostBudRepository(remote);
  getIt
    // With a maps key the form shows its Location row.
    ..registerSingleton<Env>(const Env(googleMapsApiKey: 'test-key'))
    ..registerSingleton<RemoteApiService>(remote)
    ..registerSingleton<BeaconCreateCase>(createCase)
    ..registerSingleton<PostBudCase>(PostBudCase(buds, OpIdService()))
    ..registerSingleton<ForwardCase>(
      buildTestForwardCase(
        ForwardRepository(remote, beacons, buildTestRealtimeSync().port),
        accountId: pickerViewer,
        postBudPort: buds,
      ),
    )
    ..registerSingleton<BeaconHierarchyCase>(
      buildBeaconHierarchyCaseForTest(
        BeaconHierarchyRepository(remote),
        createCase: createCase,
        beacons: beacons,
        commandStore: InMemoryBeaconChildCommandStore(),
      ),
    )
    ..allowReassignment = false;
}

/// Leaves whatever is open, without saving, and opens [route] afresh.
Future<void> openEditor(
  WidgetTester tester,
  RootRouter router,
  PageRouteInfo route,
) async {
  await router.replaceAll([const PageRouteInfo('TestHome')]);
  await settleEditor(tester);
  router.push(route).ignore();
  final post = route is PostCreateRoute;
  final field = post ? postBodyField : requestTitleField;
  await waitForEditorState(
    tester,
    () => field.evaluate().isNotEmpty && !_isLoading(tester),
    description: 'The editor should open',
  );
  await settleEditor(tester);
}

bool _isLoading(WidgetTester tester) =>
    tester.widgetList(find.byType(LinearProgressIndicator)).isNotEmpty;

/// Waits until [server] was asked for [operation] at least [times] times and
/// the editor took the answer.
Future<Map<String, dynamic>> waitForSave(
  WidgetTester tester,
  CoverServer server,
  String operation, {
  bool Function(Map<String, dynamic> sent)? where,
}) async {
  Iterable<Map<String, dynamic>> matching() =>
      server.sentTo(operation).where(where ?? (_) => true);
  await waitForEditorState(
    tester,
    () => matching().isNotEmpty,
    description:
        'The editor should send $operation'
        '${where == null ? '' : ' with the new choice'}; '
        'it sent ${server.sentTo(operation)}',
  );
  await waitQuietly(tester, const Duration(milliseconds: 150));
  return matching().last;
}

/// Lets real time pass, longer than either editor's autosave delay by default.
Future<void> waitQuietly(
  WidgetTester tester, [
  Duration time = const Duration(milliseconds: 1900),
]) async {
  final timer = Stopwatch()..start();
  while (timer.elapsed < time) {
    await tester.pump(const Duration(milliseconds: 35));
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  await settleEditor(tester);
}

/// The translations [english] has in the app, so no wording is prescribed.
Set<String> _translated(String english, String language) {
  Map<String, dynamic> arb(String language) =>
      jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
          as Map<String, dynamic>;
  final local = arb(language);
  return {
    for (final MapEntry(:key, :value) in arb('en').entries)
      if (value == english && local[key] is String) local[key] as String,
  };
}

Finder coverDone([String language = 'en']) =>
    spokenButton(_translated('Done', language));

Finder coverReset([String language = 'en']) =>
    spokenButton(_translated('Reset', language));

/// Opens the icon and color choices from the form on screen, or stays when
/// they already are.
Future<void> openCoverChoices(
  WidgetTester tester, [
  String language = 'en',
]) async {
  final choice = spokenButton({coverIconNames[language]!.first});
  if (choice.evaluate().isNotEmpty) return;
  final opener = find.byKey(const Key('BeaconCover.SourceSymbol'));
  final row = find.byKey(const Key('BeaconCreate.CoverRow'));
  if (opener.evaluate().isEmpty && row.evaluate().isNotEmpty) {
    await revealEditorControl(tester, row);
    await tester.tap(row);
    await waitForEditorState(
      tester,
      () => opener.evaluate().isNotEmpty,
      description: 'The editor should offer to choose an icon and a color',
    );
    await settleEditor(tester);
  }
  expect(
    opener,
    findsOneWidget,
    reason: 'The editor should offer to choose an icon and a color',
  );
  await revealEditorControl(tester, opener);
  await tester.tap(opener);
  await settleEditor(tester);
  expect(
    choice,
    findsOneWidget,
    reason: 'The cover sheet should offer named icons',
  );
}

/// Picks [name] in the open sheet.
Future<void> chooseCover(WidgetTester tester, String name) async {
  final option = spokenButton({name});
  expect(option, findsOneWidget, reason: 'The sheet should offer $name');
  await tester.ensureVisible(option);
  await settleEditor(tester);
  await tester.tap(option);
  await settleEditor(tester);
}

/// Closes the sheet with Done, and any cover panel under it.
Future<void> finishCover(
  WidgetTester tester, [
  String language = 'en',
]) async {
  final done = coverDone(language);
  expect(done, findsOneWidget, reason: 'The sheet should offer Done');
  await tester.ensureVisible(done);
  await settleEditor(tester);
  await tester.tap(done);
  await settleEditor(tester);
  expect(
    spokenButton({coverIconNames[language]!.first}),
    findsNothing,
    reason: 'Done should close the icon and color choices',
  );
  await closeCoverPanels(tester);
}

/// Back to the bare form, whichever cover panels are open.
Future<void> closeCoverPanels(WidgetTester tester) async {
  final formKeys = {
    PostCreateScreen.textFieldKey,
    TestIds.key(TestIds.requestTitle),
  };
  final form = find.byWidgetPredicate(
    (widget) => formKeys.contains(widget.key),
    skipOffstage: false,
  );
  final page = ModalRoute.of(tester.element(form.first))!;
  page.navigator!.popUntil((route) => route == page);
  await settleEditor(tester);
}

/// What a cover shows: a drawn [glyph] on a [fill], or a decoded [photo].
typedef CoverLook = ({String? glyph, Color? fill, bool photo});

String? _glyphIn(Finder place) {
  for (final widget
      in find
          .descendant(of: place, matching: find.byType(RichText))
          .evaluate()) {
    final text = (widget.widget as RichText).text.toPlainText();
    if (text.runes.length == 1) return text;
  }
  return null;
}

final _preview = find.byKey(const Key('BeaconCover.Preview'));

/// The cover preview on screen; the topmost one when a sheet repeats it.
CoverLook coverLook(WidgetTester tester) {
  expect(_preview, findsWidgets, reason: 'The editor should preview the cover');
  final place = _preview.last;
  final decoded = find.descendant(of: place, matching: find.byType(RawImage));
  final glyph = _glyphIn(place);
  Color? fill;
  if (glyph != null) {
    final edge = tester.element(place);
    find
        .descendant(of: place, matching: find.byType(RichText))
        .evaluate()
        .first
        .visitAncestorElements((ancestor) {
          fill = switch (ancestor.widget) {
            ColoredBox(:final color) => color,
            DecoratedBox(decoration: BoxDecoration(:final color)) => color,
            DecoratedBox(decoration: ShapeDecoration(:final color)) => color,
            Material(:final color) => color,
            _ => null,
          };
          if (fill?.a == 0) fill = null;
          return fill == null && ancestor != edge;
        });
  }
  return (
    glyph: glyph,
    fill: fill,
    photo:
        glyph == null &&
        tester
            .widgetList<RawImage>(decoded)
            .any((image) => image.image != null),
  );
}

/// Opens the panel that holds the preview, when the form itself has none.
Future<CoverLook> lookAtCover(WidgetTester tester) async {
  if (_preview.evaluate().isEmpty) {
    final row = find.byKey(const Key('BeaconCreate.CoverRow'));
    if (row.evaluate().isNotEmpty) {
      await revealEditorControl(tester, row);
      await tester.tap(row);
      // The panel opens once a save under way has finished.
      await waitForEditorState(
        tester,
        () => _preview.evaluate().isNotEmpty,
        description: 'The editor should preview the cover',
      );
      await settleEditor(tester);
    }
  }
  return coverLook(tester);
}

/// Waits until the preview on screen has read its photo.
Future<void> waitForPhoto(WidgetTester tester) => waitForEditorState(
  tester,
  () => coverLook(tester).photo,
  description: 'The preview should show the photo',
);

/// The remove button of the attached cover photo.
Finder coverPhotoRemoval() => find.byWidgetPredicate(
  (widget) => switch (widget.key) {
    ValueKey<String>(:final value) => value.startsWith('BeaconImage.Remove.'),
    _ => false,
  },
);

/// The glyph drawn on the icon option called [name].
String optionGlyph(WidgetTester tester, String name) {
  final glyph = _glyphIn(spokenButton({name}));
  expect(glyph, isNotNull, reason: '$name should draw its icon');
  return glyph!;
}

/// The neutral placeholder: the campaign icon on the theme's neutral tile.
Matcher isNeutralCover(WidgetTester tester) => isA<CoverLook>()
    .having(
      (look) => look.glyph,
      'glyph',
      String.fromCharCode(Icons.campaign_outlined.codePoint),
    )
    .having(
      (look) => look.fill,
      'fill',
      Theme.of(
        tester.element(find.byType(Scaffold).first),
      ).colorScheme.surfaceContainerHighest,
    )
    .having((look) => look.photo, 'photo', isFalse);

/// The hue a person would call by the option's English name.
const _hues = {
  'Blue': (185, 245),
  'Green': (80, 185),
  'Orange': (10, 43),
  'Purple': (245, 325),
  'Yellow': (43, 75),
};

Matcher isTinted(String color) => predicate<Color?>((fill) {
  if (fill == null) return false;
  final hsl = HSLColor.fromColor(fill);
  final (from, to) = _hues[color]!;
  return hsl.saturation > 0 && hsl.hue >= from && hsl.hue < to;
}, 'a $color fill');
