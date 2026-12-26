// The VM runner supports mirrors, which the Flutter workspace analyzer hides.
// The use case is looked up by name so that every suite compiles and says what
// is missing; call it with static types once it exists, if you like.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:meta/meta.dart';
import 'package:postgres/postgres.dart' hide Type;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';

/// The spelling of the server's own quiet-forwards operations: the one place
/// where the tests take it from.
///
/// The names are free. Whoever builds the operations may spell them, their
/// arguments and their answers differently and changes them here only; every
/// suite asserts effects and never a name of its own.
abstract final class QuietSpelling {
  /// The injectable use case, resolved from the production graph.
  static const useCase = 'QuietForwardsCase';

  /// `state({userId})`: the viewer's own [offers] and active [quiets].
  static const state = #state;
  static const offers = #offers;
  static const quiets = #quiets;

  /// `acceptOffer({userId, offerId})` and `declineOffer({userId, offerId})`.
  static const accept = #acceptOffer;
  static const decline = #declineOffer;

  /// `quietSender({userId, senderId})`: a manual quiet. Returns the id of the
  /// change (a String), which `undoQuietSender({userId, changeId})` takes back.
  static const quietManually = #quietSender;
  static const undoManual = #undoQuietSender;

  /// `showAsUsual({userId, senderId})`.
  static const showAsUsual = #showAsUsual;

  static const user = #userId;
  static const sender = #senderId;
  static const offer = #offerId;
  static const change = #changeId;

  /// Fields of one offer: a String, a String and a `BeaconKind`.
  static const offerId = #id;
  static const senderId = #senderId;
  static const kind = #kind;

  /// Further fields of one quiet: an enum, a DateTime and a nullable DateTime.
  /// A manual quiet is either one row without a kind or one row per kind.
  static const source = #source;
  static const startedAt = #startedAt;
  static const endsAt = #endsAt;

  /// Names of the enum values [source] takes.
  static const automatic = 'automatic';
  static const acceptedOffer = 'acceptedOffer';
  static const manual = 'manual';

  /// Every table that keeps a quiet, an offer or a refusal starts with this.
  static const tablePrefix = 'quiet_forward';

  /// The stamp on a forward edge.
  static const deliveryColumn = 'quiet_delivery';
}

const kindRequest = 0;
const kindPost = 1;

typedef PendingOffer = ({String id, String sender, int kind});

typedef ActiveQuiet = ({
  String sender,
  int kind,
  String source,
  DateTime startedAt,
  DateTime? endsAt,
});

/// What one viewer may read about their own quiets and offers.
@immutable
final class QuietReading {
  const QuietReading(this.offers, this.quiets);

  final List<PendingOffer> offers;
  final List<ActiveQuiet> quiets;

  /// `(sender, kind)` of every pending offer.
  List<(String, int)> get offered => [
    for (final offer in offers) (offer.sender, offer.kind),
  ];

  /// `(sender, kind, source)` of every active quiet.
  List<(String, int, String)> get quieted => [
    for (final quiet in quiets) (quiet.sender, quiet.kind, quiet.source),
  ];

  @override
  bool operator ==(Object other) =>
      other is QuietReading && '$other' == toString();

  @override
  int get hashCode => toString().hashCode;

  @override
  String toString() => 'offers $offers, quiets $quiets';
}

/// Calls the quiet-forwards use case of the production graph.
final class QuietForwards {
  const QuietForwards();

  static Object _useCase() {
    for (final library in vm.currentMirrorSystem().libraries.values) {
      final dynamic found =
          library.declarations[const Symbol(QuietSpelling.useCase)];
      if (found != null &&
          '${library.uri}'.startsWith('package:tentura_server/')) {
        return getIt.get<Object>(
          // ignore: avoid_dynamic_calls, a ClassMirror the analyzer cannot name
          type: found.reflectedType as Type,
        );
      }
    }
    fail(
      'the server has no ${QuietSpelling.useCase} yet: it neither keeps nor '
      'answers which forwards are quiet',
    );
  }

  static Future<Object?> _call(Symbol method, Map<Symbol, Object?> arguments) =>
      vm
              .reflect(_useCase())
              .invoke(method, const <Object?>[], arguments)
              .reflectee
          as Future<Object?>;

  static Object? _field(Object? row, Symbol name) =>
      vm.reflect(row).getField(name).reflectee as Object?;

  static List<Object?> _rows(Object? state, Symbol name) =>
      (_field(state, name)! as Iterable<Object?>).toList();

  /// `BeaconKind` or its stored number.
  static int _kind(Object kind) =>
      kind is int ? kind : _field(kind, #value)! as int;

  static String _key(String sender, int kind) => '$sender $kind';

  Future<QuietReading> state(String viewer) async {
    final state = await _call(QuietSpelling.state, {
      QuietSpelling.user: viewer,
    });
    final offers = [
      for (final row in _rows(state, QuietSpelling.offers))
        (
          id: _field(row, QuietSpelling.offerId)! as String,
          sender: _field(row, QuietSpelling.senderId)! as String,
          kind: _kind(_field(row, QuietSpelling.kind)!),
        ),
    ]..sort((a, b) => _key(a.sender, a.kind).compareTo(_key(b.sender, b.kind)));
    final quiets = [
      for (final row in _rows(state, QuietSpelling.quiets))
        for (final kind in switch (_field(row, QuietSpelling.kind)) {
          null => const [kindRequest, kindPost],
          final Object only => [_kind(only)],
        })
          (
            sender: _field(row, QuietSpelling.senderId)! as String,
            kind: kind,
            source: (_field(row, QuietSpelling.source)! as Enum).name,
            startedAt: (_field(row, QuietSpelling.startedAt)! as DateTime)
                .toUtc(),
            endsAt: (_field(row, QuietSpelling.endsAt) as DateTime?)?.toUtc(),
          ),
    ]..sort((a, b) => _key(a.sender, a.kind).compareTo(_key(b.sender, b.kind)));
    return QuietReading(offers, quiets);
  }

  Future<void> accept(String viewer, String offerId) =>
      _call(QuietSpelling.accept, {
        QuietSpelling.user: viewer,
        QuietSpelling.offer: offerId,
      });

  Future<void> decline(String viewer, String offerId) =>
      _call(QuietSpelling.decline, {
        QuietSpelling.user: viewer,
        QuietSpelling.offer: offerId,
      });

  Future<String> quietManually(String viewer, String sender) async =>
      (await _call(QuietSpelling.quietManually, {
            QuietSpelling.user: viewer,
            QuietSpelling.sender: sender,
          }))!
          as String;

  Future<void> undoManual(String viewer, String changeId) =>
      _call(QuietSpelling.undoManual, {
        QuietSpelling.user: viewer,
        QuietSpelling.change: changeId,
      });

  Future<void> showAsUsual(String viewer, String sender) =>
      _call(QuietSpelling.showAsUsual, {
        QuietSpelling.user: viewer,
        QuietSpelling.sender: sender,
      });

  /// Makes a call that may be refused with an exception or simply do nothing;
  /// both are allowed, so the caller must compare what is stored before and
  /// after. A programming error is no refusal and still fails the test.
  static Future<void> attempt(Future<void> Function() call) async {
    try {
      await call();
    } on Exception catch (_) {}
  }
}

/// The tables that keep quiets, offers and refusals.
Future<List<String>> quietForwardTables(Session db) async {
  final tables = [
    for (final row in await db.execute(
      Sql.named(
        'SELECT table_name FROM information_schema.tables '
        "WHERE table_schema = 'public' AND table_type = 'BASE TABLE' "
        'AND starts_with(table_name, @prefix) ORDER BY 1',
      ),
      parameters: {'prefix': QuietSpelling.tablePrefix},
    ))
      row.single! as String,
  ];
  expect(
    tables,
    isNotEmpty,
    reason: 'the server keeps no quiet-forwards state yet',
  );
  return tables;
}

/// Forgets every quiet, offer and refusal; does nothing without the tables.
Future<void> clearQuietForwards(Session db) async {
  for (final row in await db.execute(
    Sql.named(
      'SELECT table_name FROM information_schema.tables '
      "WHERE table_schema = 'public' AND table_type = 'BASE TABLE' "
      'AND starts_with(table_name, @prefix)',
    ),
    parameters: {'prefix': QuietSpelling.tablePrefix},
  )) {
    await db.execute('TRUNCATE TABLE public."${row.single}" CASCADE');
  }
}

/// The whole stored quiet-forwards state, for "nothing changed" checks.
Future<List<Object?>> storedQuietForwards(Session db) async => [
  for (final table in await quietForwardTables(db))
    [
      table,
      for (final row in await db.execute(
        'SELECT to_jsonb(t)::text FROM public."$table" t ORDER BY 1',
      ))
        row.single,
    ],
];

/// Makes every write to the quiet-forwards tables fail until
/// [repairQuietForwards], as a broken disk or a bug in the rule would.
///
/// With [atCommit] every statement succeeds and only the commit fails, so
/// whatever was done before it must turn out not to have happened.
Future<void> breakQuietForwards(Session db, {bool atCommit = false}) async {
  await db.execute(r'''
CREATE OR REPLACE FUNCTION public.test_quiet_forwards_broken() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'quiet forwards are broken for this test';
END
$$
''');
  for (final table in await quietForwardTables(db)) {
    if (atCommit) {
      await db.execute('''
CREATE CONSTRAINT TRIGGER zzz_test_broken
AFTER INSERT OR UPDATE OR DELETE ON public."$table"
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION public.test_quiet_forwards_broken()
''');
      continue;
    }
    await db.execute('''
CREATE OR REPLACE TRIGGER zzz_test_broken
AFTER INSERT OR UPDATE OR DELETE ON public."$table"
FOR EACH ROW EXECUTE FUNCTION public.test_quiet_forwards_broken()
''');
  }
}

Future<void> repairQuietForwards(Session db) => db.execute(
  'DROP FUNCTION IF EXISTS public.test_quiet_forwards_broken() CASCADE',
);
