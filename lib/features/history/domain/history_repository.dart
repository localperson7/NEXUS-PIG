import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/src/rust/api/history.dart';

/// Platform-neutral contract for querying paginated transaction history.
abstract class HistoryRepository {
  Future<HistoryPage> loadPage(
    HistoryFilter filter, {
    HistoryCursor? cursor,
    int pageSize,
    bool Function()? isCurrent,
  });

  Future<List<CurrencyTotalsDto>> summarize(
    HistoryFilter filter, {
    bool Function()? isCurrent,
  });

  Future<bool> hasAnyTransactions();

  Future<HistoryEntry?> findEntry(String transactionId);
}
