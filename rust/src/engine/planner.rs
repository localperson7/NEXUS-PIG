//! Integer savings schedules and progress against an immutable plan baseline.

use std::collections::BTreeMap;
use std::error::Error;
use std::fmt::{self, Display, Formatter};

use super::{CurrencyCode, MoneyAmount, SavingsError};

const MONTH_ENDS: [u32; 13] = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365];
const MAX_YEAR: u32 = 9_999;
const CHART_INSTALLMENTS: u32 = 64;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ScheduleFrequency {
    Daily,
    Weekly,
    Monthly,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PlanInput {
    pub target_minor: i64,
    pub saved_minor: i64,
    pub currency: CurrencyCode,
    pub today: i32,
    pub start_date: i32,
    pub deadline: i32,
    pub frequency: ScheduleFrequency,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PlanPoint {
    pub date: i32,
    pub amount_minor: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlanRecommendation {
    pub remaining_minor: i64,
    pub contribution_count: u32,
    pub regular_minor: i64,
    pub regular_count: u32,
    pub final_minor: i64,
    pub next_date: Option<i32>,
    pub next_minor: i64,
    pub is_complete: bool,
    pub is_overfunded: bool,
    pub is_feasible: bool,
    pub is_deadline_passed: bool,
    pub schedule: Vec<PlanPoint>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TransactionDelta {
    pub date: i32,
    pub delta_minor: i64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlanStatus {
    OnTrack,
    Ahead,
    Behind,
    Completed,
    DeadlinePassed,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlanProgress {
    pub planned_minor: i64,
    pub actual_minor: i64,
    pub difference_minor: i64,
    pub status: PlanStatus,
    pub planned: Vec<PlanPoint>,
    pub actual: Vec<PlanPoint>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlannerError {
    InvalidDate,
    InvalidMoney(SavingsError),
    InvalidHistory,
    ArithmeticOverflow,
}

impl Display for PlannerError {
    fn fmt(&self, f: &mut Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidDate => f.write_str("planner date must be a valid Gregorian YYYYMMDD"),
            Self::InvalidMoney(error) => Display::fmt(error, f),
            Self::InvalidHistory => {
                f.write_str("planner ledger history does not match its balance")
            }
            Self::ArithmeticOverflow => f.write_str("arithmetic overflow during plan calculation"),
        }
    }
}

impl Error for PlannerError {}

impl From<SavingsError> for PlannerError {
    fn from(value: SavingsError) -> Self {
        Self::InvalidMoney(value)
    }
}

/// Gregorian date in 1..=9999. The engine never performs elapsed-time arithmetic.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
struct Date {
    year: u32,
    month: u32,
    day: u32,
}

impl Date {
    fn parse(encoded: i32) -> Result<Self, PlannerError> {
        let encoded = u32::try_from(encoded).map_err(|_| PlannerError::InvalidDate)?;
        let date = Self {
            year: encoded / 10_000,
            month: encoded / 100 % 100,
            day: encoded % 100,
        };
        if !(1..=MAX_YEAR).contains(&date.year)
            || !(1..=12).contains(&date.month)
            || !(1..=days_in_month(date.year, date.month)).contains(&date.day)
        {
            return Err(PlannerError::InvalidDate);
        }
        Ok(date)
    }

    fn encode(self) -> i32 {
        (self.year * 10_000 + self.month * 100 + self.day) as i32
    }

    fn ordinal(self) -> u32 {
        days_before_year(self.year)
            + MONTH_ENDS[(self.month - 1) as usize]
            + u32::from(self.month > 2 && is_leap_year(self.year))
            + self.day
            - 1
    }

    /// Inverse of ordinal for an already-bounded day within the calendar.
    fn from_ordinal(ordinal: u32) -> Self {
        let mut low = 1;
        let mut high = MAX_YEAR;
        while low < high {
            let middle = low + (high - low).div_ceil(2);
            if days_before_year(middle) <= ordinal {
                low = middle;
            } else {
                high = middle - 1;
            }
        }

        let mut month = 1;
        let mut day = ordinal - days_before_year(low) + 1;
        while day > days_in_month(low, month) {
            day -= days_in_month(low, month);
            month += 1;
        }
        Self {
            year: low,
            month,
            day,
        }
    }

    fn month_index(self) -> u32 {
        (self.year - 1) * 12 + self.month - 1
    }

    fn with_month_offset(self, offset: u32) -> Self {
        let index = self.month_index() + offset;
        let year = index / 12 + 1;
        let month = index % 12 + 1;
        Self {
            year,
            month,
            day: self.day.min(days_in_month(year, month)),
        }
    }
}

fn days_before_year(year: u32) -> u32 {
    let previous = year - 1;
    365 * previous + previous / 4 - previous / 100 + previous / 400
}

fn is_leap_year(year: u32) -> bool {
    year.is_multiple_of(4) && (!year.is_multiple_of(100) || year.is_multiple_of(400))
}

fn days_in_month(year: u32, month: u32) -> u32 {
    MONTH_ENDS[month as usize] - MONTH_ENDS[(month - 1) as usize]
        + u32::from(month == 2 && is_leap_year(year))
}

#[derive(Debug, Clone, Copy)]
struct Schedule {
    anchor: Date,
    frequency: ScheduleFrequency,
}

impl Schedule {
    /// Number of dates on or before end, starting at the anchor.
    fn through(self, end: Date) -> u32 {
        if end < self.anchor {
            return 0;
        }
        match self.frequency {
            ScheduleFrequency::Daily => end.ordinal() - self.anchor.ordinal() + 1,
            ScheduleFrequency::Weekly => (end.ordinal() - self.anchor.ordinal()) / 7 + 1,
            ScheduleFrequency::Monthly => {
                let offset = end.month_index() - self.anchor.month_index();
                offset + u32::from(self.date_at(offset) <= end)
            }
        }
    }

    /// Called only for a date known to fit the schedule's calendar bounds.
    fn date_at(self, index: u32) -> Date {
        match self.frequency {
            ScheduleFrequency::Daily => Date::from_ordinal(self.anchor.ordinal() + index),
            ScheduleFrequency::Weekly => Date::from_ordinal(self.anchor.ordinal() + 7 * index),
            ScheduleFrequency::Monthly => self.anchor.with_month_offset(index),
        }
    }
}

#[derive(Debug, Clone, Copy)]
struct Plan {
    baseline_date: Date,
    deadline: Date,
    schedule: Schedule,
    skipped: u32,
    count: u32,
    saved_minor: i64,
    remaining_minor: i64,
    quotient: i64,
    remainder: i64,
    overfunded: bool,
}

impl Plan {
    fn new(input: PlanInput) -> Result<Self, PlannerError> {
        validate_amounts(input.target_minor, input.saved_minor, input.currency)?;
        let baseline_date = Date::parse(input.today)?;
        let deadline = Date::parse(input.deadline)?;
        let schedule = Schedule {
            anchor: Date::parse(input.start_date)?,
            frequency: input.frequency,
        };
        let remaining_minor = (input.target_minor - input.saved_minor).max(0);
        let skipped = if baseline_date > schedule.anchor {
            schedule.through(Date::from_ordinal(baseline_date.ordinal() - 1))
        } else {
            0
        };
        let count = if remaining_minor == 0 {
            0
        } else {
            schedule.through(deadline).saturating_sub(skipped)
        };
        let (quotient, remainder) = if count == 0 {
            (0, 0)
        } else {
            let count = i64::from(count);
            (remaining_minor / count, remaining_minor % count)
        };

        Ok(Self {
            baseline_date,
            deadline,
            schedule,
            skipped,
            count,
            saved_minor: input.saved_minor,
            remaining_minor,
            quotient,
            remainder,
            overfunded: input.saved_minor > input.target_minor,
        })
    }

    /// With the remainder paid one unit at a time in the first installments,
    /// this cumulative expression is bounded between baseline and target.
    fn balance_after(self, count: u32) -> i64 {
        let count = i64::from(count);
        self.saved_minor + self.quotient * count + count.min(self.remainder)
    }

    fn balance_through(self, date: Date) -> i64 {
        let count = self
            .schedule
            .through(date.min(self.deadline))
            .saturating_sub(self.skipped)
            .min(self.count);
        self.balance_after(count)
    }

    fn chart(self, marker: Option<Date>) -> Vec<PlanPoint> {
        let mut points = vec![point(self.baseline_date, self.saved_minor)];
        let samples = self.count.min(CHART_INSTALLMENTS);
        for sample in 0..samples {
            let index = if samples > 1 {
                (self.count - 1) * sample / (samples - 1)
            } else {
                0
            };
            points.push(point(
                self.schedule.date_at(self.skipped + index),
                self.balance_after(index + 1),
            ));
        }
        if self.baseline_date <= self.deadline {
            points.push(point(self.deadline, self.balance_after(self.count)));
        }
        if let Some(date) =
            marker.filter(|date| *date >= self.baseline_date && *date <= self.deadline)
        {
            points.push(point(date, self.balance_through(date)));
        }
        points.sort_by_key(|point| point.date);
        points.dedup();
        points
    }
}

fn validate_amounts(target: i64, saved: i64, currency: CurrencyCode) -> Result<(), PlannerError> {
    MoneyAmount::positive(target, currency)?;
    MoneyAmount::non_negative(saved, currency)?;
    Ok(())
}

fn point(date: Date, amount_minor: i64) -> PlanPoint {
    PlanPoint {
        date: date.encode(),
        amount_minor,
    }
}

/// Recomputes the amount needed on each remaining date in the same currency.
/// Start, today, and deadline are inclusive. Past opportunities are excluded.
pub fn recommend(input: PlanInput) -> Result<PlanRecommendation, PlannerError> {
    let plan = Plan::new(input)?;
    let is_complete = plan.remaining_minor == 0;
    let has_dates = plan.count > 0;
    let regular_minor = plan.quotient + i64::from(plan.remainder > 0);
    Ok(PlanRecommendation {
        remaining_minor: plan.remaining_minor,
        contribution_count: plan.count,
        regular_minor,
        regular_count: if plan.remainder > 0 {
            u32::try_from(plan.remainder).map_err(|_| PlannerError::ArithmeticOverflow)?
        } else {
            plan.count
        },
        final_minor: plan.quotient,
        next_date: has_dates.then(|| plan.schedule.date_at(plan.skipped).encode()),
        next_minor: regular_minor,
        is_complete,
        is_overfunded: plan.overfunded,
        is_feasible: is_complete || has_dates,
        is_deadline_passed: plan.deadline < plan.baseline_date,
        schedule: plan.chart(None),
    })
}

/// Compares an immutable original schedule with confirmed ledger entries.
/// A scheduled installment dated today is due by the end of today.
pub fn evaluate(
    baseline: PlanInput,
    current_date: i32,
    current_target_minor: i64,
    current_saved_minor: i64,
    transactions: impl IntoIterator<Item = TransactionDelta>,
) -> Result<PlanProgress, PlannerError> {
    let plan = Plan::new(baseline)?;
    let current_date = Date::parse(current_date)?;
    validate_amounts(current_target_minor, current_saved_minor, baseline.currency)?;
    let planned_minor = plan.balance_through(current_date);

    // The snapshot is keyed by ledger order. A newly recorded transaction may
    // have the previous local date after a clock or time-zone change.
    let mut by_date = BTreeMap::<Date, i128>::new();
    let mut full_balance = i128::from(plan.saved_minor);
    for transaction in transactions {
        let date = Date::parse(transaction.date)?.max(plan.baseline_date);
        let delta = i128::from(transaction.delta_minor);
        let total = by_date.entry(date).or_default();
        *total = total
            .checked_add(delta)
            .ok_or(PlannerError::ArithmeticOverflow)?;
        full_balance = full_balance
            .checked_add(delta)
            .ok_or(PlannerError::ArithmeticOverflow)?;
    }
    if full_balance != i128::from(current_saved_minor) {
        return Err(PlannerError::InvalidHistory);
    }

    let mut actual_minor = plan.saved_minor;
    let mut actual = vec![point(plan.baseline_date, actual_minor)];
    for (date, delta) in by_date.range(..=current_date) {
        let next_balance = i128::from(actual_minor)
            .checked_add(*delta)
            .ok_or(PlannerError::ArithmeticOverflow)?;
        actual_minor = i64::try_from(next_balance).map_err(|_| PlannerError::ArithmeticOverflow)?;
        if actual_minor < 0 {
            return Err(PlannerError::InvalidHistory);
        }
        actual.push(point(*date, actual_minor));
    }
    actual.dedup();

    let prior_due = current_date
        .ordinal()
        .checked_sub(1)
        .map_or(plan.saved_minor, |day| {
            plan.balance_through(Date::from_ordinal(day))
        });
    let status = if actual_minor >= current_target_minor {
        PlanStatus::Completed
    } else if current_date > plan.deadline {
        PlanStatus::DeadlinePassed
    } else if actual_minor < prior_due {
        PlanStatus::Behind
    } else if actual_minor > planned_minor {
        PlanStatus::Ahead
    } else {
        PlanStatus::OnTrack
    };

    Ok(PlanProgress {
        planned_minor,
        actual_minor,
        difference_minor: actual_minor - planned_minor,
        status,
        planned: plan.chart(Some(current_date)),
        actual,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plan(frequency: ScheduleFrequency, today: i32, start_date: i32, deadline: i32) -> PlanInput {
        PlanInput {
            target_minor: 100,
            saved_minor: 0,
            currency: CurrencyCode::Uzs,
            today,
            start_date,
            deadline,
            frequency,
        }
    }

    fn schedule_dates(plan: PlanInput) -> Vec<i32> {
        let plan = Plan::new(plan).unwrap();
        (0..plan.count)
            .map(|index| plan.schedule.date_at(plan.skipped + index).encode())
            .collect()
    }

    fn movement(date: i32, delta_minor: i64) -> TransactionDelta {
        TransactionDelta { date, delta_minor }
    }

    #[test]
    fn daily_counts_today_and_deadline_and_allocates_every_minor_unit() {
        let input = plan(ScheduleFrequency::Daily, 20260131, 20260130, 20260202);
        let recommendation = recommend(input).unwrap();
        assert_eq!(recommendation.remaining_minor, 100);
        assert_eq!(recommendation.contribution_count, 3);
        assert_eq!(recommendation.regular_minor, 34);
        assert_eq!(recommendation.regular_count, 1);
        assert_eq!(recommendation.final_minor, 33);
        assert_eq!(recommendation.next_date, Some(20260131));
        assert_eq!(recommendation.next_minor, 34);
        assert!(recommendation.is_feasible);
        assert_eq!(
            recommendation.schedule,
            [
                PlanPoint {
                    date: 20260131,
                    amount_minor: 0
                },
                PlanPoint {
                    date: 20260131,
                    amount_minor: 34
                },
                PlanPoint {
                    date: 20260201,
                    amount_minor: 67
                },
                PlanPoint {
                    date: 20260202,
                    amount_minor: 100
                },
            ]
        );
    }

    #[test]
    fn todays_contribution_is_not_overdue_until_tomorrow() {
        let input = plan(ScheduleFrequency::Daily, 20260101, 20260101, 20260103);
        let today = evaluate(input, 20260101, 100, 0, []).unwrap();
        assert_eq!(today.planned_minor, 34);
        assert_eq!(today.status, PlanStatus::OnTrack);

        let tomorrow = evaluate(input, 20260102, 100, 0, []).unwrap();
        assert_eq!(tomorrow.status, PlanStatus::Behind);

        let caught_up = evaluate(input, 20260102, 100, 34, [movement(20260102, 34)]).unwrap();
        assert_eq!(caught_up.planned_minor, 67);
        assert_eq!(caught_up.status, PlanStatus::OnTrack);
    }

    #[test]
    fn weekly_keeps_the_weekday_across_years_and_skips_missed_dates() {
        let input = plan(ScheduleFrequency::Weekly, 20260101, 20251225, 20260115);
        assert_eq!(schedule_dates(input), [20260101, 20260108, 20260115]);
        let after_due_date = PlanInput {
            today: 20260102,
            ..input
        };
        assert_eq!(schedule_dates(after_due_date), [20260108, 20260115]);
    }

    #[test]
    fn monthly_clamps_29th_30th_and_31st_and_restores_the_original_day() {
        for (anchor, february, march, april) in [
            (20240129, 20240229, 20240329, 20240429),
            (20240130, 20240229, 20240330, 20240430),
            (20240131, 20240229, 20240331, 20240430),
            (20250129, 20250228, 20250329, 20250429),
            (20250130, 20250228, 20250330, 20250430),
            (20250131, 20250228, 20250331, 20250430),
        ] {
            let input = plan(ScheduleFrequency::Monthly, anchor, anchor, april);
            assert_eq!(schedule_dates(input), [anchor, february, march, april]);
        }
    }

    #[test]
    fn months_do_not_invent_dates_before_start_or_after_deadline() {
        let input = plan(ScheduleFrequency::Monthly, 20260228, 20260131, 20260330);
        assert_eq!(schedule_dates(input), [20260228]);
        assert_eq!(recommend(input).unwrap().next_minor, 100);

        let after_february = PlanInput {
            today: 20260301,
            ..input
        };
        let skipped = recommend(after_february).unwrap();
        assert!(!skipped.is_feasible);
        assert!(!skipped.is_deadline_passed);
        assert_eq!(skipped.next_date, None);

        let unavailable_start = PlanInput {
            start_date: 20260331,
            ..input
        };
        assert!(!recommend(unavailable_start).unwrap().is_feasible);
    }

    #[test]
    fn gregorian_century_leap_rule_and_year_limits() {
        let leap = plan(ScheduleFrequency::Daily, 20000228, 20000228, 20000301);
        assert_eq!(schedule_dates(leap), [20000228, 20000229, 20000301]);
        let ordinary = plan(ScheduleFrequency::Daily, 21000228, 21000228, 21000301);
        assert_eq!(schedule_dates(ordinary), [21000228, 21000301]);
        let invalid = PlanInput {
            today: 21000229,
            ..ordinary
        };
        assert_eq!(recommend(invalid), Err(PlannerError::InvalidDate));
        for date in [10101, 16000229, 20240301, 99991231] {
            let parsed = Date::parse(date).unwrap();
            assert_eq!(Date::from_ordinal(parsed.ordinal()), parsed);
        }
    }

    #[test]
    fn same_day_only_works_when_today_is_a_scheduled_date() {
        let same_day = plan(ScheduleFrequency::Monthly, 20260228, 20260131, 20260228);
        assert_eq!(recommend(same_day).unwrap().next_minor, 100);

        let unscheduled_day = plan(ScheduleFrequency::Weekly, 20260228, 20260226, 20260228);
        let recommendation = recommend(unscheduled_day).unwrap();
        assert!(!recommendation.is_feasible);
        assert!(!recommendation.is_deadline_passed);
        assert_eq!(recommendation.contribution_count, 0);
    }

    #[test]
    fn past_deadline_has_no_recommendation_but_completed_goals_need_nothing() {
        let past = plan(ScheduleFrequency::Daily, 20260202, 20260101, 20260201);
        let recommendation = recommend(past).unwrap();
        assert!(!recommendation.is_feasible);
        assert!(recommendation.is_deadline_passed);
        assert_eq!(recommendation.next_date, None);
        assert_eq!(recommendation.regular_minor, 0);
        assert_eq!(recommendation.final_minor, 0);

        for saved_minor in [100, 150] {
            let result = recommend(PlanInput {
                saved_minor,
                ..past
            })
            .unwrap();
            assert!(result.is_complete && result.is_feasible);
            assert_eq!(result.is_overfunded, saved_minor > 100);
            assert_eq!(result.remaining_minor, 0);
            assert_eq!(result.contribution_count, 0);
        }
    }

    #[test]
    fn tiny_remaining_amount_never_forces_a_negative_or_invented_contribution() {
        let input = plan(ScheduleFrequency::Daily, 20260101, 20260101, 20260103);
        let result = recommend(PlanInput {
            saved_minor: 98,
            ..input
        })
        .unwrap();
        assert_eq!(result.contribution_count, 3);
        assert_eq!(result.regular_minor, 1);
        assert_eq!(result.next_minor, 1);
        assert_eq!(result.final_minor, 0);
        assert_eq!(
            result
                .schedule
                .iter()
                .map(|point| point.amount_minor)
                .collect::<Vec<_>>(),
            [98, 99, 100, 100]
        );
    }

    #[test]
    fn large_values_and_full_calendar_span_use_bounded_samples_without_overflow() {
        let input = plan(ScheduleFrequency::Daily, 10101, 10101, 99991231);
        let result = recommend(PlanInput {
            target_minor: i64::MAX,
            ..input
        })
        .unwrap();
        assert_eq!(result.contribution_count, 3_652_059);
        assert!(result.schedule.len() <= CHART_INSTALLMENTS as usize + 2);
        assert_eq!(
            result.schedule.first(),
            Some(&point(Date::parse(10101).unwrap(), 0))
        );
        assert_eq!(
            result.schedule.last(),
            Some(&point(Date::parse(99991231).unwrap(), i64::MAX))
        );
        assert_eq!(result.regular_minor, result.final_minor + 1);

        let one_installment = PlanInput {
            deadline: 10101,
            target_minor: i64::MAX,
            ..input
        };
        let result = recommend(one_installment).unwrap();
        assert_eq!(result.regular_minor, i64::MAX);
        assert_eq!(result.final_minor, i64::MAX);
    }

    #[test]
    fn balance_history_uses_only_real_entries_and_preserves_the_original_baseline() {
        let original = PlanInput {
            target_minor: 1000,
            saved_minor: 100,
            ..plan(ScheduleFrequency::Weekly, 20260101, 20260108, 20260129)
        };
        let initial = recommend(original).unwrap();
        assert_eq!(initial.regular_minor, 225);
        let before_first_due = evaluate(original, 20260107, 1000, 100, []).unwrap();
        assert_eq!(before_first_due.status, PlanStatus::OnTrack);
        assert_eq!(
            before_first_due.actual,
            [PlanPoint {
                date: 20260101,
                amount_minor: 100
            }]
        );

        let transactions = [
            movement(20260110, 400),
            movement(20260113, -100),
            movement(20260113, -20),
            movement(20260113, 20),
        ];
        let deposit = evaluate(
            original,
            20260111,
            1000,
            500,
            transactions[..1].iter().copied(),
        )
        .unwrap();
        assert_eq!(deposit.status, PlanStatus::Ahead);
        assert_eq!(deposit.difference_minor, 175);

        let withdrawal = evaluate(original, 20260116, 1000, 400, transactions).unwrap();
        assert_eq!(withdrawal.status, PlanStatus::Behind);
        assert_eq!(withdrawal.planned_minor, 550);
        assert_eq!(withdrawal.actual_minor, 400);
        assert_eq!(withdrawal.difference_minor, -150);
        assert_eq!(
            withdrawal.actual,
            [
                PlanPoint {
                    date: 20260101,
                    amount_minor: 100
                },
                PlanPoint {
                    date: 20260110,
                    amount_minor: 500
                },
                PlanPoint {
                    date: 20260113,
                    amount_minor: 400
                },
            ]
        );

        let missed = recommend(PlanInput {
            today: 20260116,
            ..original
        })
        .unwrap();
        assert_eq!(missed.regular_minor, 450);
        let recalculated = recommend(PlanInput {
            today: 20260116,
            saved_minor: 400,
            ..original
        })
        .unwrap();
        assert_eq!(recalculated.regular_minor, 300);
        let new_target = recommend(PlanInput {
            today: 20260116,
            target_minor: 1300,
            saved_minor: 400,
            deadline: 20260205,
            ..original
        })
        .unwrap();
        assert_eq!(new_target.regular_minor, 300);
        assert_eq!(recommend(original).unwrap(), initial);

        let completed = evaluate(original, 20260115, 400, 400, transactions).unwrap();
        assert_eq!(completed.status, PlanStatus::Completed);
        let expired = evaluate(original, 20260130, 1000, 400, transactions).unwrap();
        assert_eq!(expired.status, PlanStatus::DeadlinePassed);
        assert_eq!(expired.planned_minor, 1000);
    }

    #[test]
    fn as_of_date_excludes_future_entries_without_creating_transactions() {
        let input = plan(ScheduleFrequency::Daily, 20260101, 20260102, 20260103);
        let result = evaluate(input, 20260101, 100, 75, [movement(20260102, 75)]).unwrap();
        assert_eq!(result.actual_minor, 0);
        assert_eq!(result.planned_minor, 0);
        assert_eq!(
            result.actual,
            [PlanPoint {
                date: 20260101,
                amount_minor: 0
            }]
        );
    }

    #[test]
    fn invalid_input_and_overflow_fail_without_changing_any_amounts() {
        let input = plan(ScheduleFrequency::Daily, 20260101, 20260101, 20260102);
        assert_eq!(
            recommend(PlanInput {
                saved_minor: -1,
                ..input
            }),
            Err(PlannerError::InvalidMoney(
                SavingsError::NegativeSavedAmount
            ))
        );
        assert_eq!(
            recommend(PlanInput {
                target_minor: 0,
                ..input
            }),
            Err(PlannerError::InvalidMoney(
                SavingsError::NonPositiveTargetAmount
            ))
        );
        assert_eq!(
            evaluate(input, 20260102, 100, 20, [movement(20260101, 10)]),
            Err(PlannerError::InvalidHistory)
        );
        assert_eq!(
            evaluate(
                input,
                20260102,
                100,
                i64::MAX,
                [
                    movement(20260101, i64::MAX),
                    movement(20260101, 1),
                    movement(20260102, -1),
                ],
            ),
            Err(PlannerError::ArithmeticOverflow)
        );
    }
}
