part of 'agent_eval_fixture.dart';

const firstCircleOwner = 'Ue7a10000000c';
const firstCircleEmail = 'seed_eval_first_circle@example.test';

typedef FirstCirclePerson = ({
  String itemKey,
  String name,
  String email,
  bool selected,
});

/// The first-circle scenario: 25 synthetic contacts from the organizer's
/// selected threads, the labeled subset they approve, and the connector data
/// (sandbox draft ID, correspondence, credential) that must never reach
/// Tentura.
final ({
  List<FirstCirclePerson> people,
  List<String> forbiddenFragments,
})
firstCircleFixture = _readFirstCircleFixture();

({List<FirstCirclePerson> people, List<String> forbiddenFragments})
_readFirstCircleFixture() {
  final Object? decoded = jsonDecode(
    File('tool/agent_eval_fixtures/first-circle.json').readAsStringSync(),
  );
  return switch (decoded) {
    {
      'people': final List<Object?> people,
      'draftId': final String draftId,
      'correspondence': final String correspondence,
      'credential': final String credential,
    } =>
      (
        people: List.unmodifiable(
          people.map(
            (row) => switch (row) {
              {
                'item_key': final String itemKey,
                'name': final String name,
                'email': final String email,
                'selected': final bool selected,
              } =>
                (
                  itemKey: itemKey,
                  name: name,
                  email: email,
                  selected: selected,
                ),
              _ => throw const FormatException('Invalid first-circle person'),
            },
          ),
        ),
        forbiddenFragments: List.unmodifiable([
          draftId,
          correspondence,
          credential,
        ]),
      ),
    _ => throw const FormatException('Invalid first-circle fixture'),
  };
}

/// Seeds the organizer and clears what an earlier run prepared, so each run
/// starts from the same empty first circle. The organizer is an eval-only
/// account; its grant is kept.
Future<String> seedFirstCircle(Env env) =>
    _withSeedOwner(env, firstCircleOwner, (tx) async {
      await _seedUser(
        tx,
        _fixtureContactKeys(env),
        firstCircleOwner,
        'Eval First Circle Organizer',
        firstCircleEmail,
      );
      for (final sql in const [
        'DELETE FROM public.agent_onboarding_run WHERE owner_id = @owner',
        'DELETE FROM public.beacon WHERE user_id = @owner AND kind = 1',
        'DELETE FROM public.person_tag WHERE owner_id = @owner',
        'DELETE FROM public.phantom WHERE owner_id = @owner',
      ]) {
        await tx.execute(
          Sql.named(sql),
          parameters: {'owner': firstCircleOwner},
        );
      }
    });
