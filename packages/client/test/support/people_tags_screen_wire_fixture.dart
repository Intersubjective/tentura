import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/port/people_tags_repository_port.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tag_suggestion_case.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/screen/people_tags_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../features/people_tags/people_tags_json_fixture.dart';
import 'mock_stack_router_scope.dart';
import 'remote_wire_harness.dart';
import 'test_realtime_sync.dart';

class PeopleTagsScreenWireFixture {
  static const names = ['Соседи', 'Коллеги'];
  static const retryLabel = 'Повторить';
  static const addLabel = '+ Тег';
  static const headerLabel = 'Ваши теги';
  static const createdName = 'Читатели';

  final sent = <WireSent>[];
  bool rejectTags = false;
  Future<void>? tagsGate;
  bool suggestionsDisabled = false;
  List<bool> filterValues = [];
  List<Map<String, dynamic>> tags = [
    personTagWireFixture(id: 'Ta', name: names.first, ord: 1),
    personTagWireFixture(id: 'Tb', name: names.last, ord: 2),
  ];
  late final TestRealtimeSyncPort realtime;
  late final _CountedReads _repository;

  int get tagReads => _repository.tagReads;
  Iterable<WireSent> get tagCreates =>
      sent.where((request) => request.operationName == 'PersonTagCreate');

  static Finder get error => find.byType(ScreenLoadErrorPanel);
  static Finder get retry => find.descendant(
    of: error,
    matching: find.text(retryLabel),
  );
  static Finder get empty => find.byType(TenturaEmptyState);
  static Finder get ownHeader => find.byWidgetPredicate(
    (widget) => widget is TenturaSectionHeader && widget.label == headerLabel,
    description: 'the $headerLabel section header',
  );
  static Finder get ownRows => find.byWidgetPredicate(
    (widget) =>
        widget is PopupMenuButton &&
        widget.key is ValueKey<String> &&
        (widget.key! as ValueKey<String>).value.startsWith(
          'people-tags-row-menu-',
        ),
    description: 'own tag row menus',
  );

  Future<void> run(WidgetTester tester, Future<void> Function() body) =>
      withRemoteWire(
        const {},
        sent,
        (remote) async {
          final sync = buildTestRealtimeSync();
          realtime = sync.port;
          final wire = PeopleTagsRepository(remote);
          _repository = _CountedReads(wire);
          final logger = Logger('PeopleTagsScreenWireFixture');
          final peopleTags = PeopleTagsCase(
            _repository,
            sync.case_,
            env: const Env(),
            logger: logger,
          );
          GetIt.I
            ..registerSingleton<Logger>(logger)
            ..registerSingleton<RealtimeSyncCase>(sync.case_)
            ..registerSingleton<PeopleTagsRepositoryPort>(_repository)
            ..registerSingleton<PeopleTagsCase>(peopleTags)
            ..registerSingleton<PeopleTagSuggestionCase>(
              PeopleTagSuggestionCase(wire),
            );
          addTearDown(() async {
            await peopleTags.dispose();
            await realtime.dispose();
            await GetIt.I.reset();
          });
          try {
            await body();
          } finally {
            // Unmount the screen before tearing down its streams and transport.
            await tester.pumpWidget(const SizedBox.shrink());
          }
        },
        errorFor: (request) =>
            request.operationName == 'PersonTags' && rejectTags
            ? {'message': 'Tags are temporarily unavailable'}
            : null,
        responseFor: _respond,
        useSeedAuth: true,
        deferClose: addTearDown,
      );

  Future<Map<String, dynamic>> _respond(WireSent request) async {
    switch (request.operationName) {
      case 'PersonTags':
        await tagsGate;
        return {'__typename': 'query_root', 'personTags': tags};
      case 'PersonTagMemberships':
        return {'__typename': 'query_root', 'personTagMemberships': <Object>[]};
      case 'PersonTagCreate':
        final tag = personTagWireFixture(
          id: 'Tnew',
          name: request.variables['name'] as String,
          ord: tags.length + 1,
        );
        tags = [...tags, tag];
        return {'__typename': 'mutation_root', 'personTagCreate': tag};
      case 'PersonAutoTags':
        return {
          '__typename': 'query_root',
          'personAutoTags': [
            for (var i = 0; i < filterValues.length; i++) _auto(i + 1),
          ],
        };
      case 'PersonAutoTagPrefSet':
        final kind = request.variables['kind'] as int;
        filterValues[kind - 1] = request.variables['showInFilters'] as bool;
        return {
          '__typename': 'mutation_root',
          'personAutoTagPrefSet': _auto(kind),
        };
      case 'PersonTagSuggestionState':
        return {
          '__typename': 'query_root',
          'personTagSuggestionState': _suggestions,
        };
      case 'PersonTagSuggestionRecord':
        suggestionsDisabled = request.variables['outcome'] == 'disabled';
        return {
          '__typename': 'mutation_root',
          'personTagSuggestionRecord': _suggestions,
        };
      default:
        throw StateError(
          'Unexpected People tags request: ${request.operationName}',
        );
    }
  }

  Map<String, dynamic> _auto(int kind) => {
    '__typename': 'v2_PersonAutoTag',
    'kind': kind,
    'count': 2,
    'showInFilters': filterValues[kind - 1],
  };

  Map<String, dynamic> get _suggestions => {
    '__typename': 'v2_PersonTagSuggestionState',
    'canSuggest': !suggestionsDisabled,
    'disabled': suggestionsDisabled,
    'silencedUntil': null,
  };

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: wrapWithMockStackRouter(
          const TenturaResponsiveScope(child: PeopleTagsScreen()),
        ),
      ),
    );
    await tester.pump();
  }
}

/// Count at the repository boundary, before Ferry can dedupe two identical
/// requests on the wire and hide a second reload from the test.
class _CountedReads extends Fake implements PeopleTagsRepositoryPort {
  _CountedReads(this.wire);

  final PeopleTagsRepository wire;
  int tagReads = 0;

  @override
  Future<List<PersonTag>> personTags() {
    tagReads++;
    return wire.personTags();
  }

  @override
  Future<List<PersonTagMembers>> personTagMemberships() =>
      wire.personTagMemberships();

  @override
  Future<List<PersonAutoTag>> personAutoTags() => wire.personAutoTags();

  @override
  Future<PersonTagSuggestionState> personTagSuggestionState() =>
      wire.personTagSuggestionState();

  @override
  Future<PersonAutoTag> personAutoTagPrefSet({
    required int kind,
    required bool showInFilters,
  }) => wire.personAutoTagPrefSet(kind: kind, showInFilters: showInFilters);

  @override
  Future<PersonTag> personTagCreate({
    required String name,
    required String clientOpId,
    String? glyph,
    int? color,
    int? fromAutoKind,
    String? fromBeaconId,
  }) => wire.personTagCreate(
    name: name,
    clientOpId: clientOpId,
    glyph: glyph,
    color: color,
    fromAutoKind: fromAutoKind,
    fromBeaconId: fromBeaconId,
  );
}
