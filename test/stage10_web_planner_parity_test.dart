import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/core/platform/platform_int.dart';
import 'package:nexus_pig/features/planner/domain/savings_planner_engine.dart';
import 'package:nexus_pig/features/web/web_savings_planner_engine.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import 'support/history_app_fixture.dart';

void main() {
  const rust = RustSavingsPlannerEngine();
  const web = WebSavingsPlannerEngine();

  setUpAll(initializeHistoryRust);

  group('Stage 10 WebSavingsPlannerEngine vs RustSavingsPlannerEngine parity', () {
    void expectSameRecommendation(PlannerInputDto input) {
      final r = rust.calculatePlan(input);
      final w = web.calculatePlan(input);
      expect(w.remainingMinor, r.remainingMinor);
      expect(w.contributionCount, r.contributionCount);
      expect(w.regularMinor, r.regularMinor);
      expect(w.regularCount, r.regularCount);
      expect(w.finalMinor, r.finalMinor);
      expect(w.nextDate, r.nextDate);
      expect(w.nextMinor, r.nextMinor);
      expect(w.isComplete, r.isComplete);
      expect(w.isOverfunded, r.isOverfunded);
      expect(w.isFeasible, r.isFeasible);
      expect(w.isDeadlinePassed, r.isDeadlinePassed);
      expect(w.schedule, r.schedule);
    }

    void expectSameProgress(PlannerProgressInputDto input) {
      final r = rust.evaluatePlan(input);
      final w = web.evaluatePlan(input);
      expect(w.plannedMinor, r.plannedMinor);
      expect(w.actualMinor, r.actualMinor);
      expect(w.differenceMinor, r.differenceMinor);
      expect(w.status, r.status);
      expect(w.planned, r.planned);
      expect(w.actual, r.actual);
    }

    test('daily, weekly, monthly, leap year, and end-of-month clamping match Rust', () {
      // Daily with remainder allocation
      expectSameRecommendation(
        PlannerInputDto(
          targetMinor: toPlatformInt64(100),
          savedMinor: toPlatformInt64(0),
          currency: CurrencyDto.uzs,
          today: 20260131,
          startDate: 20260130,
          deadline: 20260202,
          frequency: PlannerFrequencyDto.daily,
        ),
      );

      // Weekly across leap day 2024-02-29
      expectSameRecommendation(
        PlannerInputDto(
          targetMinor: toPlatformInt64(120000),
          savedMinor: toPlatformInt64(20000),
          currency: CurrencyDto.usd,
          today: 20240222,
          startDate: 20240222,
          deadline: 20240314,
          frequency: PlannerFrequencyDto.weekly,
        ),
      );

      // Monthly 31st -> Feb 28/29 -> Mar 31 clamping, plus century non-leap 2100
      expectSameRecommendation(
        PlannerInputDto(
          targetMinor: toPlatformInt64(500000),
          savedMinor: toPlatformInt64(0),
          currency: CurrencyDto.eur,
          today: 20240131,
          startDate: 20240131,
          deadline: 20240430,
          frequency: PlannerFrequencyDto.monthly,
        ),
      );
      expectSameRecommendation(
        PlannerInputDto(
          targetMinor: toPlatformInt64(500000),
          savedMinor: toPlatformInt64(0),
          currency: CurrencyDto.eur,
          today: 21000131,
          startDate: 21000131,
          deadline: 21000331,
          frequency: PlannerFrequencyDto.monthly,
        ),
      );

      // Overfunded & deadline passed
      expectSameRecommendation(
        PlannerInputDto(
          targetMinor: toPlatformInt64(1000),
          savedMinor: toPlatformInt64(1250),
          currency: CurrencyDto.uzs,
          today: 20260601,
          startDate: 20260501,
          deadline: 20260515,
          frequency: PlannerFrequencyDto.weekly,
        ),
      );
    });

    test('evaluatePlan matches Rust for ahead, behind, onTrack, completed, deadlinePassed', () {
      final baseline = PlannerInputDto(
        targetMinor: toPlatformInt64(1000),
        savedMinor: toPlatformInt64(0),
        currency: CurrencyDto.uzs,
        today: 20260301,
        startDate: 20260301,
        deadline: 20260322,
        frequency: PlannerFrequencyDto.weekly,
      );

      // Ahead after deposit
      expectSameProgress(
        PlannerProgressInputDto(
          baseline: baseline,
          currentDate: 20260301,
          currentTargetMinor: toPlatformInt64(1000),
          currentSavedMinor: toPlatformInt64(400),
          transactions: [
            PlannerTransactionDto(
              date: 20260301,
              deltaMinor: toPlatformInt64(400),
            ),
          ],
        ),
      );

      // Behind after withdrawal
      expectSameProgress(
        PlannerProgressInputDto(
          baseline: baseline,
          currentDate: 20260309,
          currentTargetMinor: toPlatformInt64(1000),
          currentSavedMinor: toPlatformInt64(300),
          transactions: [
            PlannerTransactionDto(
              date: 20260301,
              deltaMinor: toPlatformInt64(400),
            ),
            PlannerTransactionDto(
              date: 20260308,
              deltaMinor: toPlatformInt64(-100),
            ),
          ],
        ),
      );

      // Completed
      expectSameProgress(
        PlannerProgressInputDto(
          baseline: baseline,
          currentDate: 20260310,
          currentTargetMinor: toPlatformInt64(1000),
          currentSavedMinor: toPlatformInt64(1000),
          transactions: [
            PlannerTransactionDto(
              date: 20260301,
              deltaMinor: toPlatformInt64(1000),
            ),
          ],
        ),
      );

      // Deadline passed
      expectSameProgress(
        PlannerProgressInputDto(
          baseline: baseline,
          currentDate: 20260325,
          currentTargetMinor: toPlatformInt64(1000),
          currentSavedMinor: toPlatformInt64(500),
          transactions: [
            PlannerTransactionDto(
              date: 20260301,
              deltaMinor: toPlatformInt64(500),
            ),
          ],
        ),
      );
    });
  });
}
