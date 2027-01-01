import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_hidden_item.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/features/constellation/domain/port/constellation_field_hide_port.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';

import '../../support/constellation_store_fixture.dart';

class _Field extends Fake implements ConstellationRepositoryPort {}

class _Hides implements ConstellationFieldHidePort {
  List<ConstellationFieldHiddenItem> rows = [];
  int reads = 0;
  bool offline = false;
  Completer<List<ConstellationFieldHiddenItem>>? next;
  final write = Completer<void>();
  int writes = 0;
  @override
  Future<List<ConstellationFieldHiddenItem>> fetchHiddenItems({
    String? cursor,
  }) async {
    reads++;
    if (offline) throw StateError('offline');
    final queued = next;
    next = null;
    if (queued != null) return queued.future;
    return rows;
  }

  @override
  Future<void> hide({
    required int targetKind,
    required String targetId,
    String? duration,
  }) {
    writes++;
    return write.future;
  }

  @override
  Future<void> unhide({
    required int targetKind,
    required String targetId,
  }) async {
    throw StateError('offline');
  }
}

void main() {
  final start = DateTime.utc(2027);
  ConstellationFieldHiddenItem row(String id, [int? days]) =>
      ConstellationFieldHiddenItem(
        targetKind: ConstellationFieldTargetKind.request,
        targetId: id,
        title: id,
        authorId: 'other',
        hiddenAt: start,
        expiresAt: days == null ? null : start.add(Duration(days: days)),
      );
  testWidgets(
    'without a Field lease: one wake-up, retry, resume and permanent rows',
    (tester) async {
      final origin = tester.binding.clock.now();
      final f = ConstellationStoreFixture(
        _Field(),
        accountId: 'me',
        now: () => start.add(tester.binding.clock.now().difference(origin)),
      );
      final port = _Hides()
        ..rows = [
          row('day', 1),
          row('week', 7),
          for (var i = 0; i < 30; i++) row('$i'),
        ];
      final hides = ConstellationFieldHideCase(port, f.store);
      await tester.pump();
      expect(hides.count, 32);
      port.offline = true;
      await tester.pump(const Duration(days: 1));
      expect(hides.failed, isTrue);
      expect(hides.count, 32);
      port
        ..offline = false
        ..rows.removeAt(0);
      await tester.pump(const Duration(seconds: 30));
      expect(hides.count, 31);
      port.rows.removeAt(0);
      await f.store.requestRefresh(ConstellationRefreshReason.resume);
      await tester.pump();
      expect(hides.count, 30);
      final reads = port.reads;
      await tester.pump(const Duration(days: 10));
      expect(port.reads, reads);
      await expectLater(
        hides.unhide(targetKind: 0, targetId: '1'),
        throwsStateError,
      );
      expect(hides.requestIds, contains('1'));
    },
  );
  testWidgets(
    'newest read wins; pending commands deduplicate and cannot cross accounts',
    (tester) async {
      final f = ConstellationStoreFixture(_Field(), accountId: 'me');
      final port = _Hides();
      final hides = ConstellationFieldHideCase(port, f.store);
      await tester.pump();
      final stale = Completer<List<ConstellationFieldHiddenItem>>();
      port.next = stale;
      final first = hides.refresh();
      port.rows = [row('current')];
      await hides.refresh();
      stale.complete([row('old')]);
      await first;
      expect(hides.requestIds, {'current'});
      final pending = hides.hide(targetKind: 0, targetId: 'new');
      expect(hides.hide(targetKind: 0, targetId: 'new'), same(pending));
      expect(port.writes, 1);
      expect(hides.count, 2);
      port.rows = [];
      f.account.add('another');
      await tester.pump();
      port.write.complete();
      await pending;
      expect(hides.count, 0);
    },
  );
}
