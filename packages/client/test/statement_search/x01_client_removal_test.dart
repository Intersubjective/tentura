@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Use the plugin's in-memory platform implementation to seed old data.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// Replace the federated platform before production DI starts.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
// Observe reads of the seeded preference through the platform API.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/auth/ui/screen/auth_login_screen.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/people_tags/ui/screen/people_tags_screen.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/features/statement/ui/screen/statements_screen.dart';
import 'package:tentura/ui/util/schedule_date_format.dart';

import '../features/beacon_create/copy_existing_action_test_support.dart';
import '../support/client_retirement_scan.dart';
import '../support/cover_choices.dart';
import '../support/phone_surface.dart';
import '../support/request_cover_harness.dart';
import '../support/statement_app_harness.dart';

const _request = 'Brequest00001';
const _privateName = 'Lex from book club';
const _note = 'Lent the blue atlas';
const _tag = 'Chess friends';
const _orphan = 'capability.privateLabels';
const _oldLabel = 'Transport';

void main() {
  test(
    'Tag-free forwarding and other client documents omit retired inputs',
    () {
      final documents = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where(
            (f) =>
                f.path.endsWith('.graphql') &&
                !f.path.endsWith('/schema.graphql'),
          );
      final violations = <String, Set<String>>{};
      var foundForward = false;
      for (final file in documents) {
        final source = file.readAsStringSync();
        if (RegExp(r'\bmutation\s+ForwardBeacon\b').hasMatch(source)) {
          foundForward = true;
        }
        final hits = retiredSelections(source).toSet();
        if (hits.isNotEmpty) violations[file.path] = hits;
      }
      expect(foundForward, isTrue);
      expect(violations, isEmpty);
    },
  );

  group('Client retirement boundary', () {
    test(
      'documents, code, generated registrations and catalogs stay clean and detect isolated regressions by path',
      () {
        final temp = Directory.systemTemp.createTempSync('retirement-');
        addTearDown(() => temp.deleteSync(recursive: true));
        File copy(String path) =>
            File('${temp.path}/$path')..createSync(recursive: true);
        // A small clean client copy, not a second scanner or a whitelist of
        // current violations. Add exactly one regression per run.
        for (final path in [
          'lib/features/beacon_threads/domain/room_host.dart',
          'lib/features/people_tags/data/gql/person_tags.graphql',
          'lib/features/beacon/data/gql/beacon_hierarchy_capabilities.graphql',
        ]) {
          File(path).copySync(copy(path).path);
        }
        copy('lib/redirect.dart').writeAsStringSync(
          "const path = '/settings/routing-mute';",
        );
        copy('l10n/app_en.arb').writeAsStringSync('{"personalTags":"Tags"}');
        expect(retirementViolations(temp), isEmpty);
        for (final (path, body) in [
          ('lib/query.graphql', 'query Details { beacon { old: needs } }'),
          (
            'lib/save.graphql',
            r'mutation Save($primaryNeedSlug: String) { edit(primaryNeedSlug: $primaryNeedSlug) }',
          ),
          ('lib/reader.dart', 'final port = get<CapabilityRepositoryPort>();'),
          (
            'lib/di_current.config.dart',
            'gh.singleton<CapabilityRepository>();',
          ),
          (
            'lib/widget.dart',
            "import 'ui/widget/help_tag_visibility_notice.dart';",
          ),
          ('lib/label.graphql', 'query MyRoutingTags { viewer { id } }'),
          ('l10n/app_ru.arb', '{"helpTagVisibilityFallback":"Старое"}'),
          ('lib/preferences.dart', "prefs.getString('$_orphan');"),
          ('lib/db.dart', 'class CapabilityLabels extends Table {}'),
          (
            'lib/cache.dart',
            "db.execute('CREATE TABLE capability_cache (id text)');",
          ),
        ]) {
          final file = copy(path)..writeAsStringSync(body);
          expect(retirementViolations(temp).keys, [path], reason: body);
          file.deleteSync();
        }
        expect(
          Directory('lib')
              .listSync(recursive: true)
              .whereType<File>()
              .where(
                (f) =>
                    f.path.endsWith('.graphql') &&
                    !f.path.endsWith('/schema.graphql'),
              )
              .any(
                (f) => RegExp(
                  r'\bquery\s+BeaconHierarchyCapabilities\b',
                ).hasMatch(f.readAsStringSync()),
              ),
          isTrue,
        );
        expect(File('lib/app/di/di_current.config.dart').existsSync(), isTrue);
        expect(retirementViolations(Directory.current), isEmpty);
      },
    );
  });

  for (final lang in ['en', 'ru']) {
    testWidgets(
      'A pre-upgrade draft keeps its ordinary fields and cover without reading or writing categories ($lang)',
      (tester) async {
        final server = _DraftServer();
        await withCoverEditor(
          tester,
          server,
          (router) async {
            await openEditor(
              tester,
              router,
              BeaconCreateRoute(draftId: _request),
            );
            expect(
              MediaQuery.sizeOf(tester.element(requestTitleField)),
              kPhoneSurface,
            );
            expect(fieldText(tester, requestTitleField), 'Move chairs');
            expect(
              fieldText(tester, requestDescriptionField),
              'Six folding chairs',
            );
            final day = formatScheduleDate(
              DateTime(2100, 5, 2),
              localeName: lang,
              now: DateTime.now(),
            );
            expect(find.textContaining(day, findRichText: true), findsWidgets);
            expect(
              find.textContaining('Old mill', findRichText: true),
              findsWidgets,
            );
            expect(
              find.byKey(const Key('BeaconCreate.RequirementsRow')),
              findsNothing,
            );
            expect(
              find.textContaining(
                RegExp(
                  'Requirements|Transport|Tools|Требования|Транспорт|Инструменты',
                ),
              ),
              findsNothing,
            );
            await openCoverChoices(tester, lang);
            expect(chosenCover(tester, lang), {
              coverIconNames[lang]![3],
              coverColorNames[lang]![1],
            });
            await finishCover(tester, lang);
            if (requestTitleField.evaluate().isEmpty) {
              await tester.scrollUntilVisible(
                requestTitleField,
                -140,
                scrollable: find.byType(Scrollable).first,
                maxScrolls: 10,
              );
            }
            await revealEditorControl(tester, requestTitleField);
            await tester.enterText(requestTitleField, 'Bring chairs');
            await tester.pump();
            final sent = await waitForSave(tester, server, 'BeaconUpdateDraft');
            expect(sent['id'], _request);
            expect(sent['title'], 'Bring chairs');
            expect(sent['description'], 'Six folding chairs');
            expect(sent['addressLabel'], 'Old mill');
            expect(sent['coordinates'], {'lat': 55.5, 'long': 37.25});
            expect(sent['deadlineDate'], '2100-05-02');
            expect(sent['heroIconId'], 'heart');
            expect(sent['heroColorId'], 'green');
            expect(
              sent.keys,
              isNot(
                contains(
                  anyOf('needs', 'primaryNeedSlug', 'primary_need_slug'),
                ),
              ),
            );
            expect(tester.takeException(), isNull);
            expect(server.documents.join(), contains('BeaconFetchById'));
            expect(server.documents.join(), contains('BeaconUpdateDraft'));
            expect(server.documents.expand(retiredSelections), isEmpty);
          },
          locale: Locale(lang),
          phone: true,
        );
      },
    );
  }

  for (final (path, screen) in [
    ('/settings/routing-mute', StatementsScreen),
    ('/beacon/view/$_request', BeaconViewScreen),
    ('/profile/view/${alex.id}', ProfileViewScreen),
    ('/settings/people-tags', PeopleTagsScreen),
  ]) {
    statementTest(
      'Signed-in cold start opens $path without the retired palette',
      (tester, app) async {
        app.peer.surroundings['beacon_by_pk'] = coverRow(id: _request);
        await app.openAt(path);
        await app.until(
          'destination $screen',
          () => find.byType(screen).evaluate().isNotEmpty,
        );
        expect(
          app.address,
          screen == StatementsScreen ? kPathStatements : path,
        );
        _expectCurrentTheme(tester, screen);
      },
    );
  }
  statementTest(
    'Signed-out cold start guards the old settings link without loading statements or the retired palette',
    (tester, app) async {
      await app.openAt('/settings/routing-mute');
      await app.until(
        'sign-in',
        () => find.byType(AuthLoginScreen).evaluate().isNotEmpty,
      );
      expect(app.address, kPathSignIn);
      expect(find.byType(StatementsScreen, skipOffstage: false), findsNothing);
      expect(app.peer.calls, isEmpty);
      _expectCurrentTheme(tester, AuthLoginScreen);
    },
    signedIn: false,
    arrange: (app) => app.peer.session = '',
  );

  final documents = <String>[];
  late String database;
  late _Preferences preferences;
  statementTest(
    'Cold upgrade retains the account, private name, note, personal tags and ordinary settings but discards obsolete storage',
    (tester, app) async {
      await app.openAt('$kPathProfileView/${alex.id}');
      await app.until(
        'profile',
        () => find.byType(ProfileViewScreen).evaluate().isNotEmpty,
      );
      await app.settle();
      for (final text in [_privateName, _note, _tag]) {
        expect(find.textContaining(text, findRichText: true), findsWidgets);
      }
      expect(find.textContaining(_oldLabel, findRichText: true), findsNothing);
      expect(tester.takeException(), isNull);
      expect(documents.join(), contains('myContacts'));
      expect(documents.join(), contains('personNote'));
      expect(documents.join(), contains('personTags'));
      expect(
        documents.where(
          (query) =>
              RegExp(r'\bmutation\b').hasMatch(query) &&
              RegExp(
                'statement|capability|privateLabel|routingTag|seedRoutingAttestation|revokeAcknowledgement',
                caseSensitive: false,
              ).hasMatch(query),
        ),
        isEmpty,
      );
      final db = sqlite3.open(database);
      try {
        expect(db.select('SELECT id FROM accounts').single['id'], accountA.id);
        expect(
          db.select('SELECT contact_name FROM contacts WHERE subject_id=?', [
            alex.id,
          ]).single['contact_name'],
          _privateName,
        );
        expect(
          db.select('SELECT value_text FROM settings WHERE key=?', [
            'layout',
          ]).single['value_text'],
          'compact',
        );
        final tables = db.select(
          "SELECT name FROM sqlite_master WHERE type='table'",
        );
        expect(
          tables
              .map((row) => row['name'] as String)
              .where(capabilityStorage.hasMatch),
          isEmpty,
        );
      } finally {
        db.close();
      }
      expect(preferences.reads, isEmpty);
      final prefs = SharedPreferencesAsync();
      expect(await prefs.getBool('notifications.enabled'), isTrue);
      expect(await prefs.getString('appearance'), 'dark');
      expect(
        (await prefs.getKeys()).where(capabilityStorage.hasMatch),
        isEmpty,
      );
    },
    arrange: (app) {
      _person(app);
      app.peer.intercept = (request) {
        if (request.url.path.endsWith('/graphql')) {
          documents.add((jsonDecode(request.body) as Map)['query'] as String);
        }
        return null;
      };
    },
    beforeStartup: (directory) {
      database = '${directory.path}/main_db.sqlite';
      _seedDatabase(database);
      FlutterSecureStorage.setMockInitialValues({
        'Auth:currentAccountId': accountA.id,
        'Auth:Session:${accountA.id}': '1',
      });
      preferences = _Preferences();
      SharedPreferencesAsyncPlatform.instance = preferences;
    },
  );
}

void _expectCurrentTheme(WidgetTester tester, Type screen) {
  final theme = Theme.of(tester.element(find.byType(screen)));
  expect(
    theme.extensions.keys.map((key) => key.toString()),
    isNot(contains('TenturaCapabilityColors')),
  );
}

class _DraftServer extends CoverServer {
  _DraftServer()
    : super([
        {
          ...coverRow(
            id: _request,
            status: BeaconStatus.draft,
            title: 'Move chairs',
            description: 'Six folding chairs',
            icon: 'heart',
            color: 'green',
            symbolCover: true,
          ),
          'needs': 'transport,tools',
          'primary_need_slug': 'transport',
          'end_at': '2100-05-02T18:00:00Z',
          'deadline_date': '2100-05-02',
          'lat': 55.5,
          'long': 37.25,
          'address_label': 'Old mill',
        },
      ]);
  final documents = <String>[];
  @override
  Map<String, dynamic> selectResponse(
    String document,
    Map<String, dynamic> data,
  ) {
    documents.add(document);
    return super.selectResponse(document, data);
  }
}

void _person(StatementApp app) {
  app.peer.surroundings.addAll({
    'myContacts': [
      for (final (id, name) in [
        ('Ucontact00001', 'A contact'),
        (alex.id, _privateName),
      ])
        {
          'subjectId': id,
          'contactName': name,
          'updatedAt': '2026-01-01T12:00:00Z',
        },
    ],
    'personNote': [
      {
        '__typename': 'PersonNoteSection',
        'body': _note,
        'subjectPhantomId': null,
        'phantomName': null,
      },
    ],
    'personTags': [
      {
        '__typename': 'PersonTag',
        'id': 'Ta',
        'name': _tag,
        'glyph': '🏡',
        'color': 1,
        'ord': 1,
        'count': 1,
        'countOffField': 0,
      },
    ],
    'personTagsOf': {
      '__typename': 'v2_PersonTagsOf',
      'own': ['Ta'],
      'auto': <Object>[],
    },
    'personTagMemberships': [
      {
        '__typename': 'PersonTagMembership',
        'tagId': 'Ta',
        'personIds': [alex.id],
        'inherited': <Object>[],
      },
    ],
    'personCapabilityCues': {
      'privateLabels': [_oldLabel],
    },
  });
}

final class _Preferences extends InMemorySharedPreferencesAsync {
  _Preferences()
    : super.withData({
        'notifications.enabled': true,
        'appearance': 'dark',
        _orphan: _oldLabel,
      });
  final reads = <String>[];

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) async {
    final values = await super.getPreferences(parameters, options);
    if (values.containsKey(_orphan)) reads.add(_orphan);
    return values;
  }

  @override
  Future<String?> getString(String key, SharedPreferencesOptions options) {
    if (key == _orphan) reads.add(key);
    return super.getString(key, options);
  }
}

/// The four tables in drift_schema_v5.json, not the current app's migrations.
void _seedDatabase(String path) {
  final db = sqlite3.open(path);
  try {
    const profile =
        "display_name TEXT NOT NULL DEFAULT '', image_id TEXT NOT NULL DEFAULT '', blur_hash TEXT NOT NULL DEFAULT '', height INTEGER NOT NULL DEFAULT 0, width INTEGER NOT NULL DEFAULT 0";
    db
      ..execute('''
      CREATE TABLE accounts (id TEXT NOT NULL PRIMARY KEY, $profile, fcm_token_updated_at TEXT) WITHOUT ROWID;
      CREATE TABLE contacts (account_id TEXT NOT NULL, subject_id TEXT NOT NULL, contact_name TEXT NOT NULL, updated_at TEXT, PRIMARY KEY(account_id,subject_id)) WITHOUT ROWID;
      CREATE TABLE friends (subject_id TEXT NOT NULL, object_id TEXT NOT NULL, $profile, PRIMARY KEY(subject_id,object_id)) WITHOUT ROWID;
      CREATE TABLE settings (key TEXT NOT NULL PRIMARY KEY, value_text TEXT, value_int INTEGER, value_bool INTEGER CHECK (value_bool IN (0,1))) WITHOUT ROWID;
      PRAGMA user_version=5;
    ''')
      ..execute(
        "INSERT INTO settings(key,value_text) VALUES('layout','compact')",
      )
      ..execute('INSERT INTO accounts(id,display_name) VALUES(?,?)', [
        accountA.id,
        accountA.displayName,
      ])
      ..execute('INSERT INTO contacts VALUES(?,?,?,?)', [
        accountA.id,
        alex.id,
        _privateName,
        '2025-01-01T12:00:00Z',
      ]);
  } finally {
    db.close();
  }
}
