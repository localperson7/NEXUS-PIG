import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/features/history/data/sqlite_history_repository.dart';
import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import 'support/history_app_fixture.dart';

/// Stage 07: measured on a development machine at roughly 75 ms / 22 ms / 0 ms /
/// 30 ms. Bounds are deliberately loose so only real regressions fail.
void main() {
  setUpAll(initializeHistoryRust);
  test(
    '10 000 ledger rows stay fast to load, write, page and summarize',
    () async {
      final dir = await Directory.systemTemp.createTemp('nexus_perf_');
      final f = Fixture(dir);
      addTearDown(() async {
        await f.close();
        if (dir.existsSync()) await dir.delete(recursive: true);
      });
      await f.open();
      final ids = <String>[];
      for (var g = 0; g < 5; g++) {
        final goal = await f.goals.createGoal(
          rawName: 'Цель $g',
          rawTargetAmount: '900 000 000',
          currency: CurrencyDto.uzs,
        );
        ids.add(goal.id);
      }
      final batch = f.db.rawDatabase.batch();
      var ms = DateTime(2025, 1, 1).millisecondsSinceEpoch;
      for (final id in ids) {
        for (var i = 0; i < 2000; i++) {
          batch.insert('transactions', {
            'id': 'p-$id-$i',
            'goal_id': id,
            'kind': i % 5 == 4 ? 'withdrawal' : 'deposit',
            'amount_minor': i % 5 == 4 ? 500 : 1000,
            'currency': 'UZS',
            'note': 'Перевод $i',
            'created_at_ms': ms += 60000,
          });
        }
      }
      await batch.commit(noResult: true);
      final sw = Stopwatch()..start();
      await f.goals.load();
      expect(sw.elapsedMilliseconds, lessThan(3000), reason: 'cold load');
      sw
        ..reset()
        ..start();
      await f.goals.recordDeposit(goalId: ids.first, rawAmount: '1000');
      expect(sw.elapsedMilliseconds, lessThan(1000), reason: 'deposit');
      final repo = SqliteHistoryRepository(f.db);
      sw
        ..reset()
        ..start();
      final page = await repo.loadPage(const HistoryFilter(), pageSize: 50);
      expect(page.entries, hasLength(50));
      expect(sw.elapsedMilliseconds, lessThan(500), reason: 'first page');
      sw
        ..reset()
        ..start();
      await repo.summarize(const HistoryFilter());
      expect(sw.elapsedMilliseconds, lessThan(3000), reason: 'summary');
    },
  );
}
