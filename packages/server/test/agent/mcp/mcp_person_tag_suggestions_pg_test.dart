@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_field_tags_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => fieldTests('tag_suggestions', actor, (owner) {
  test(
    'acceptance resets the skip streak and permanent dismissal stops suggestions in the app and MCP',
    () async {
      final me = owner();
      Future<void> check({required bool disabled}) async {
        final app = appResult<JsonObject>(
          await me.graph(
            'personTagSuggestionState',
            'personTagSuggestionState { canSuggest disabled silencedUntil }',
          ),
        );
        expect(app, {
          'canSuggest': !disabled,
          'disabled': disabled,
          'silencedUntil': null,
        });
        expect(await me.read(suggestionState), app);
      }

      Future<void> skip(int step) async {
        await me.mutate(
          'personTagSuggestionRecord',
          'outcome: "skipped", clientOpId: "skip-$step"',
          '{ canSuggest }',
        );
      }

      await check(disabled: false);
      await skip(1);
      await skip(2);
      await me.apply(suggestionRecord, 'accept', {'outcome': 'accepted'});
      // Without acceptance the third skip silences suggestions for 30 days.
      await skip(3);
      await check(disabled: false);
      await me.apply(suggestionRecord, 'dismiss', {'outcome': 'disabled'});
      await check(disabled: true);
      final renewed = await actor(me.mcp, 'Different owner', allScopes: true);
      expect((await renewed.read(suggestionState))['canSuggest'], isTrue);
      await check(disabled: true);
    },
  );

  test(
    'three consecutive MCP dismissals suppress further suggestions without disabling them permanently',
    () async {
      final me = owner();
      Future<JsonObject> state() async {
        final app = appResult<JsonObject>(
          await me.graph(
            'personTagSuggestionState',
            'personTagSuggestionState { canSuggest disabled silencedUntil }',
          ),
        );
        expect(await me.read(suggestionState), app);
        expect(app['disabled'], isFalse);
        return app;
      }

      // The product records a dismissal as a skip. Only the third consecutive
      // skip starts a cooldown, unlike opting out permanently with disabled.
      for (var i = 1; i <= 2; i++) {
        await me.apply(suggestionRecord, 'dismiss-$i', {'outcome': 'skipped'});
        final pending = await state();
        expect(pending['canSuggest'], isTrue);
        expect(pending['silencedUntil'], isNull);
      }
      await me.apply(suggestionRecord, 'dismiss-3', {'outcome': 'skipped'});
      final silenced = await state();
      expect(silenced['canSuggest'], isFalse);
      final until = DateTime.parse(silenced['silencedUntil']! as String);
      expect(until.isAfter(DateTime.now()), isTrue);
      expect(await state(), silenced);
    },
  );

  test(
    'automatic tag counts, members and preferences match the app and omit blocked people',
    () async {
      final me = owner();
      final visible = await me.mutual('Visible');
      final blocked = await me.mutual('Hidden');
      await me.mcp.oauth.query(
        'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) VALUES (@peer, @viewer, @peer)',
        {'peer': blocked, 'viewer': me.id},
      );
      const mutualKind = 0;
      Future<bool> check() async {
        final app = await me.appRows(
          'personAutoTags',
          '{ kind count showInFilters }',
        );
        final tags = jsonRows((await me.read(autoTags))['tags']);
        expect(tags, unorderedEquals(app));
        final mutual = app.singleWhere((t) => t['kind'] == mutualKind);
        expect(mutual['count'], 1);
        final people = await me.graph(
          'personAutoTagMembers',
          'personAutoTagMembers(kind: $mutualKind)',
        );
        expect(people, [visible]);
        final page = await me.read(autoMembers, {'kind': mutualKind});
        expect(page['personIds'], people);
        expect(page['nextCursor'], isNull);
        if (page.containsKey('count')) expect(page['count'], 1);
        return mutual['showInFilters']! as bool;
      }

      final wasShown = await check();
      await me.apply(autoPref, 'toggle', {
        'kind': mutualKind,
        'show_in_filters': !wasShown,
      });
      expect(await check(), !wasShown);
    },
  );
});
