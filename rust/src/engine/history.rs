//! Per-currency summaries of recorded ledger movements for the History Studio.
//!
//! Amounts in different currencies are never added together. Each currency
//! keeps its own totals and monthly buckets, and every sum uses checked
//! integer arithmetic. Summaries can be built incrementally from batches, so
//! a caller never has to hold the whole ledger in memory.

use std::error::Error;
use std::fmt;

use crate::engine::currency::CurrencyCode;
use crate::engine::transactions::TransactionKind;

/// One recorded ledger row as seen by the history summary.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HistoryMovement {
    /// Direction of the recorded balance change.
    pub kind: TransactionKind,
    /// Accounting currency of the row.
    pub currency: CurrencyCode,
    /// Recorded accounting amount, always positive.
    pub amount_minor: i64,
    /// Local calendar month as `YYYYMM`.
    pub month: i32,
    /// Only originals without a compensating entry count towards money totals.
    pub affects_totals: bool,
}

/// Deposits and withdrawals recorded in one calendar month.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MonthBucket {
    /// Local calendar month as `YYYYMM`.
    pub month: i32,
    /// Sum of deposit rows in the month.
    pub deposits_minor: i64,
    /// Sum of withdrawal rows in the month.
    pub withdrawals_minor: i64,
}

/// Totals for a single currency.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CurrencyTotals {
    /// Currency all amounts below are denominated in.
    pub currency: CurrencyCode,
    /// Sum of deposit rows.
    pub deposits_minor: i64,
    /// Sum of withdrawal rows.
    pub withdrawals_minor: i64,
    /// `deposits_minor - withdrawals_minor`.
    pub net_minor: i64,
    /// Number of matching records, including cancelled and compensating rows.
    pub count: u32,
    /// Months with at least one row, oldest first.
    pub months: Vec<MonthBucket>,
}

/// Errors produced while summarizing history.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HistoryError {
    /// A row carried a zero or negative amount.
    NonPositiveAmount,
    /// A month was not a valid `YYYYMM` value.
    InvalidMonth,
    /// A sum or count exceeded its integer range.
    Overflow,
}

impl fmt::Display for HistoryError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NonPositiveAmount => {
                f.write_str("Сумма операции в истории должна быть больше нуля")
            }
            Self::InvalidMonth => f.write_str("Некорректный месяц операции в истории"),
            Self::Overflow => f.write_str("Итог истории превышает допустимый диапазон"),
        }
    }
}

impl Error for HistoryError {}

const CURRENCY_ORDER: [CurrencyCode; 3] = [CurrencyCode::Uzs, CurrencyCode::Usd, CurrencyCode::Eur];

fn add(a: i64, b: i64) -> Result<i64, HistoryError> {
    a.checked_add(b).ok_or(HistoryError::Overflow)
}

/// Adds `movements` to `previous` totals and returns the merged totals in a
/// stable currency order (`UZS`, `USD`, `EUR`), omitting currencies without rows.
///
/// # Errors
/// - [`HistoryError::NonPositiveAmount`] for a row with `amount_minor <= 0`.
/// - [`HistoryError::InvalidMonth`] for a month outside `000101..=999912`.
/// - [`HistoryError::Overflow`] if any sum or count overflows.
pub fn summarize_movements(
    previous: Vec<CurrencyTotals>,
    movements: impl IntoIterator<Item = HistoryMovement>,
) -> Result<Vec<CurrencyTotals>, HistoryError> {
    let mut totals = previous;
    for movement in movements {
        if movement.amount_minor <= 0 {
            return Err(HistoryError::NonPositiveAmount);
        }
        let month_of_year = movement.month % 100;
        if movement.month < 101 || movement.month > 999_912 || !(1..=12).contains(&month_of_year) {
            return Err(HistoryError::InvalidMonth);
        }
        let index = match totals.iter().position(|t| t.currency == movement.currency) {
            Some(index) => index,
            None => {
                totals.push(CurrencyTotals {
                    currency: movement.currency,
                    deposits_minor: 0,
                    withdrawals_minor: 0,
                    net_minor: 0,
                    count: 0,
                    months: Vec::new(),
                });
                totals.len() - 1
            }
        };
        let entry = &mut totals[index];
        entry.count = entry.count.checked_add(1).ok_or(HistoryError::Overflow)?;
        if !movement.affects_totals {
            continue;
        }
        let bucket_index = match entry
            .months
            .binary_search_by_key(&movement.month, |b| b.month)
        {
            Ok(i) => i,
            Err(i) => {
                entry.months.insert(
                    i,
                    MonthBucket {
                        month: movement.month,
                        deposits_minor: 0,
                        withdrawals_minor: 0,
                    },
                );
                i
            }
        };
        let bucket = &mut entry.months[bucket_index];
        match movement.kind {
            TransactionKind::Deposit => {
                entry.deposits_minor = add(entry.deposits_minor, movement.amount_minor)?;
                bucket.deposits_minor = add(bucket.deposits_minor, movement.amount_minor)?;
            }
            TransactionKind::Withdrawal => {
                entry.withdrawals_minor = add(entry.withdrawals_minor, movement.amount_minor)?;
                bucket.withdrawals_minor = add(bucket.withdrawals_minor, movement.amount_minor)?;
            }
        }
        entry.net_minor = entry
            .deposits_minor
            .checked_sub(entry.withdrawals_minor)
            .ok_or(HistoryError::Overflow)?;
    }
    totals.sort_by_key(|t| CURRENCY_ORDER.iter().position(|c| *c == t.currency));
    Ok(totals)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn movement(
        kind: TransactionKind,
        currency: CurrencyCode,
        amount: i64,
        month: i32,
    ) -> HistoryMovement {
        HistoryMovement {
            kind,
            currency,
            amount_minor: amount,
            month,
            affects_totals: true,
        }
    }

    #[test]
    fn currencies_are_never_combined_and_are_ordered() {
        let totals = summarize_movements(
            Vec::new(),
            [
                movement(TransactionKind::Deposit, CurrencyCode::Usd, 1_000, 202703),
                movement(TransactionKind::Deposit, CurrencyCode::Uzs, 500_000, 202703),
                movement(
                    TransactionKind::Withdrawal,
                    CurrencyCode::Uzs,
                    120_177,
                    202703,
                ),
                movement(TransactionKind::Deposit, CurrencyCode::Eur, 250, 202702),
            ],
        )
        .unwrap();
        let currencies: Vec<_> = totals.iter().map(|t| t.currency).collect();
        assert_eq!(
            currencies,
            [CurrencyCode::Uzs, CurrencyCode::Usd, CurrencyCode::Eur]
        );
        assert_eq!(totals[0].deposits_minor, 500_000);
        assert_eq!(totals[0].withdrawals_minor, 120_177);
        assert_eq!(totals[0].net_minor, 379_823);
        assert_eq!(totals[0].count, 2);
        assert_eq!(totals[1].net_minor, 1_000);
        assert_eq!(totals[2].months[0].month, 202702);
    }

    #[test]
    fn batches_merge_into_the_same_result_as_one_pass() {
        let rows = [
            movement(TransactionKind::Deposit, CurrencyCode::Uzs, 100, 202701),
            movement(TransactionKind::Deposit, CurrencyCode::Uzs, 200, 202703),
            movement(TransactionKind::Withdrawal, CurrencyCode::Uzs, 50, 202702),
            movement(TransactionKind::Deposit, CurrencyCode::Uzs, 25, 202701),
        ];
        let once = summarize_movements(Vec::new(), rows).unwrap();
        let first = summarize_movements(Vec::new(), rows[..2].iter().copied()).unwrap();
        let batched = summarize_movements(first, rows[2..].iter().copied()).unwrap();
        assert_eq!(once, batched);
        let months: Vec<_> = once[0]
            .months
            .iter()
            .map(|b| (b.month, b.deposits_minor, b.withdrawals_minor))
            .collect();
        assert_eq!(
            months,
            [(202701, 125, 0), (202702, 0, 50), (202703, 200, 0)]
        );
        assert_eq!(once[0].net_minor, 275);
    }

    #[test]
    fn cancellations_count_as_records_without_money_or_chart_activity() {
        let mut original = movement(TransactionKind::Withdrawal, CurrencyCode::Usd, 50, 202703);
        original.affects_totals = false;
        let mut reversal = movement(TransactionKind::Deposit, CurrencyCode::Usd, 50, 202704);
        reversal.affects_totals = false;

        let only_original = summarize_movements(Vec::new(), [original]).unwrap();
        assert_eq!(only_original[0].count, 1);
        let both = summarize_movements(only_original, [reversal]).unwrap();
        assert_eq!(both[0].count, 2);
        assert_eq!(both[0].deposits_minor, 0);
        assert_eq!(both[0].withdrawals_minor, 0);
        assert_eq!(both[0].net_minor, 0);
        assert!(both[0].months.is_empty());
    }

    #[test]
    fn net_can_be_negative_for_a_period_of_withdrawals() {
        let totals = summarize_movements(
            Vec::new(),
            [movement(
                TransactionKind::Withdrawal,
                CurrencyCode::Eur,
                912,
                202704,
            )],
        )
        .unwrap();
        assert_eq!(totals[0].net_minor, -912);
        assert!(summarize_movements(Vec::new(), []).unwrap().is_empty());
    }

    #[test]
    fn invalid_rows_and_overflow_are_rejected() {
        for amount in [0, -1] {
            assert_eq!(
                summarize_movements(
                    Vec::new(),
                    [movement(
                        TransactionKind::Deposit,
                        CurrencyCode::Uzs,
                        amount,
                        202701
                    )]
                ),
                Err(HistoryError::NonPositiveAmount)
            );
        }
        for month in [0, 202700, 202713, 1_000_001] {
            assert_eq!(
                summarize_movements(
                    Vec::new(),
                    [movement(
                        TransactionKind::Deposit,
                        CurrencyCode::Uzs,
                        1,
                        month
                    )]
                ),
                Err(HistoryError::InvalidMonth)
            );
        }
        assert_eq!(
            summarize_movements(
                Vec::new(),
                [
                    movement(
                        TransactionKind::Deposit,
                        CurrencyCode::Uzs,
                        i64::MAX,
                        202701
                    ),
                    movement(TransactionKind::Deposit, CurrencyCode::Uzs, 1, 202701),
                ]
            ),
            Err(HistoryError::Overflow)
        );
    }
}
