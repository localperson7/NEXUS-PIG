//! Flutter bridge for per-currency History Studio summaries.

use super::savings::{CurrencyDto, TransactionKindDto};
use crate::engine::history::{summarize_movements, CurrencyTotals, HistoryMovement, MonthBucket};

/// One recorded ledger row passed to the summary.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HistoryMovementDto {
    pub kind: TransactionKindDto,
    pub currency: CurrencyDto,
    /// Recorded accounting amount in `currency` minor units.
    pub amount_minor: i64,
    /// Local calendar month as `YYYYMM`.
    pub month: i32,
    /// Whether the persisted row contributes to the activity totals.
    pub affects_totals: bool,
}

/// Deposits and withdrawals recorded in one month.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MonthBucketDto {
    pub month: i32,
    pub deposits_minor: i64,
    pub withdrawals_minor: i64,
}

/// Totals for one currency. Different currencies are never added together.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CurrencyTotalsDto {
    pub currency: CurrencyDto,
    pub deposits_minor: i64,
    pub withdrawals_minor: i64,
    pub net_minor: i64,
    pub count: u32,
    /// Months with activity, oldest first.
    pub months: Vec<MonthBucketDto>,
}

impl From<CurrencyTotals> for CurrencyTotalsDto {
    fn from(value: CurrencyTotals) -> Self {
        Self {
            currency: value.currency.into(),
            deposits_minor: value.deposits_minor,
            withdrawals_minor: value.withdrawals_minor,
            net_minor: value.net_minor,
            count: value.count,
            months: value
                .months
                .into_iter()
                .map(|b| MonthBucketDto {
                    month: b.month,
                    deposits_minor: b.deposits_minor,
                    withdrawals_minor: b.withdrawals_minor,
                })
                .collect(),
        }
    }
}

impl From<CurrencyTotalsDto> for CurrencyTotals {
    fn from(value: CurrencyTotalsDto) -> Self {
        Self {
            currency: value.currency.into(),
            deposits_minor: value.deposits_minor,
            withdrawals_minor: value.withdrawals_minor,
            net_minor: value.net_minor,
            count: value.count,
            months: value
                .months
                .into_iter()
                .map(|b| MonthBucket {
                    month: b.month,
                    deposits_minor: b.deposits_minor,
                    withdrawals_minor: b.withdrawals_minor,
                })
                .collect(),
        }
    }
}

/// Adds a batch of `movements` to `previous` totals (pass an empty list for
/// the first batch) and returns the merged per-currency totals.
///
/// # Errors
/// Returns a Russian message for a non-positive amount, an invalid month or
/// an integer overflow.
pub fn summarize_history_api(
    previous: Vec<CurrencyTotalsDto>,
    movements: Vec<HistoryMovementDto>,
) -> Result<Vec<CurrencyTotalsDto>, String> {
    summarize_movements(
        previous.into_iter().map(CurrencyTotals::from).collect(),
        movements.into_iter().map(|m| HistoryMovement {
            kind: m.kind.into(),
            currency: m.currency.into(),
            amount_minor: m.amount_minor,
            month: m.month,
            affects_totals: m.affects_totals,
        }),
    )
    .map(|totals| totals.into_iter().map(CurrencyTotalsDto::from).collect())
    .map_err(|err| err.to_string())
}
