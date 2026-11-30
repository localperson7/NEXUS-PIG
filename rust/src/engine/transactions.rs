//! Ledger replay, transaction validation, and reversal planning in exact integer arithmetic.

use std::collections::HashSet;
use std::error::Error;
use std::fmt;

use crate::engine::currency::CurrencyCode;
use crate::engine::progress::{calculate_goal_progress, GoalProgressSnapshot, SavingsError};
use crate::engine::validation::{parse_target_amount, ValidationError};

/// Maximum number of Unicode scalar values allowed in an optional transaction note.
pub const MAX_TRANSACTION_NOTE_CHARS: usize = 120;

/// Maximum permitted saved balance in minor units, leaving safe headroom below `i64::MAX`.
pub const MAX_SAVED_MINOR: i64 = 900_000_000_000_000;

/// Direction of a savings ledger transaction.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum TransactionKind {
    /// Adds funds to the goal balance.
    Deposit,
    /// Removes funds from the goal balance.
    Withdrawal,
}

impl TransactionKind {
    /// Returns the inverse transaction direction used when reversing an entry.
    #[must_use]
    pub const fn opposite(self) -> Self {
        match self {
            Self::Deposit => Self::Withdrawal,
            Self::Withdrawal => Self::Deposit,
        }
    }
}

/// Domain errors returned by transaction validation, ledger replay, and reversal planning.
///
/// User-facing Russian messages are formatted in [`fmt::Display`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransactionError {
    /// Underlying amount parsing or validation failure.
    Validation(ValidationError),
    /// Requested transaction currency differs from the goal's currency.
    CurrencyMismatch {
        /// Goal's authoritative currency.
        expected: CurrencyCode,
        /// Currency supplied on the transaction.
        actual: CurrencyCode,
    },
    /// Withdrawal or deposit reversal would drive balance below zero.
    InsufficientBalance {
        /// Current available saved minor units.
        available_minor: i64,
        /// Requested withdrawal minor units.
        requested_minor: i64,
    },
    /// Resulting saved balance exceeds [`MAX_SAVED_MINOR`].
    BalanceOverflow,
    /// Optional note exceeded [`MAX_TRANSACTION_NOTE_CHARS`].
    NoteTooLong {
        /// Maximum permitted character count.
        max_chars: usize,
        /// Actual character count after trimming.
        actual_chars: usize,
    },
    /// Optional note contained ASCII or Unicode control characters.
    InvalidNoteCharacters,
    /// Ledger entry belonged to a different goal ID.
    GoalIdMismatch,
    /// Target transaction has already been reversed.
    DuplicateReversal,
    /// Attempted to reverse an entry that is itself a reversal.
    CannotReverseReversal,
    /// Target transaction ID was not found in the goal's ledger.
    TransactionNotFound,
    /// Ledger entry had malformed fields (such as empty ID or non-positive amount).
    InvalidLedgerEntry,
    /// Underlying savings progress calculation error.
    Savings(SavingsError),
}

impl fmt::Display for TransactionError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Validation(err) => err.fmt(f),
            Self::CurrencyMismatch { expected, .. } => write!(
                f,
                "Операции в другой валюте появятся на Этапе 04 (валюта цели: {})",
                expected.code()
            ),
            Self::InsufficientBalance { .. } => f.write_str("Нельзя забрать больше накопленного"),
            Self::BalanceOverflow => f.write_str("Итоговый баланс превышает допустимый лимит"),
            Self::NoteTooLong {
                max_chars,
                actual_chars,
            } => write!(
                f,
                "Заметка слишком длинная: {actual_chars} из {max_chars} символов"
            ),
            Self::InvalidNoteCharacters => {
                f.write_str("Заметка содержит недопустимые управляющие символы")
            }
            Self::GoalIdMismatch => f.write_str("Операция не принадлежит выбранной цели"),
            Self::DuplicateReversal => f.write_str("Эта операция уже была отменена"),
            Self::CannotReverseReversal => {
                f.write_str("Корректирующую запись нельзя отменить повторно")
            }
            Self::TransactionNotFound => f.write_str("Операция для отмены не найдена"),
            Self::InvalidLedgerEntry => f.write_str("Некорректная запись в журнале операций"),
            Self::Savings(err) => err.fmt(f),
        }
    }
}

impl Error for TransactionError {}

impl From<ValidationError> for TransactionError {
    fn from(value: ValidationError) -> Self {
        Self::Validation(value)
    }
}

impl From<SavingsError> for TransactionError {
    fn from(value: SavingsError) -> Self {
        Self::Savings(value)
    }
}

/// Immutable ledger entry representing a recorded deposit, withdrawal, or reversal.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LedgerEntry {
    /// Unique transaction identifier.
    pub id: String,
    /// Owning goal identifier.
    pub goal_id: String,
    /// Direction of the entry (`Deposit` or `Withdrawal`).
    pub kind: TransactionKind,
    /// Positive amount in integer minor units.
    pub amount_minor: i64,
    /// Currency of `amount_minor`.
    pub currency: CurrencyCode,
    /// If this entry is a reversal, the ID of the original entry it reverses.
    pub reversed_transaction_id: Option<String>,
}

/// Result of validating a candidate deposit or withdrawal before persisting it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ValidatedTransaction {
    /// Validated direction of the transaction.
    pub kind: TransactionKind,
    /// Parsed positive amount in minor units.
    pub amount_minor: i64,
    /// Currency of the transaction.
    pub currency: CurrencyCode,
    /// Normalized optional note (`None` if omitted or whitespace-only).
    pub normalized_note: Option<String>,
    /// Authoritative saved balance after applying this transaction.
    pub resulting_saved_minor: i64,
    /// Authoritative goal progress snapshot after applying this transaction.
    pub resulting_progress: GoalProgressSnapshot,
}

/// Validated compensating entry plan for reversing a previously recorded transaction.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReversalPlan {
    /// Direction of the compensating reversal entry (opposite of the original entry).
    pub reversal_kind: TransactionKind,
    /// Exact minor-unit amount of the original entry being reversed.
    pub amount_minor: i64,
    /// Goal currency.
    pub currency: CurrencyCode,
    /// Identifier of the original entry being reversed.
    pub target_transaction_id: String,
    /// Authoritative saved balance after appending the reversal entry.
    pub resulting_saved_minor: i64,
    /// Authoritative goal progress snapshot after appending the reversal entry.
    pub resulting_progress: GoalProgressSnapshot,
}

/// Validates and normalizes an optional transaction note.
///
/// `None` or whitespace-only strings normalize to `Ok(None)`.
///
/// # Errors
/// - [`TransactionError::InvalidNoteCharacters`] if any character satisfies `char::is_control`.
/// - [`TransactionError::NoteTooLong`] if the trimmed length exceeds [`MAX_TRANSACTION_NOTE_CHARS`].
pub fn validate_note(raw: Option<&str>) -> Result<Option<String>, TransactionError> {
    let Some(text) = raw else {
        return Ok(None);
    };

    let trimmed = text.trim();
    if trimmed.is_empty() {
        return Ok(None);
    }

    if trimmed.chars().any(char::is_control) {
        return Err(TransactionError::InvalidNoteCharacters);
    }

    let actual_chars = trimmed.chars().count();
    if actual_chars > MAX_TRANSACTION_NOTE_CHARS {
        return Err(TransactionError::NoteTooLong {
            max_chars: MAX_TRANSACTION_NOTE_CHARS,
            actual_chars,
        });
    }

    Ok(Some(trimmed.to_string()))
}

/// Validates a candidate deposit or withdrawal and computes the resulting balance
/// and goal progress snapshot using exact `i128` integer arithmetic.
///
/// # Errors
/// - [`TransactionError::CurrencyMismatch`] if `requested_currency != goal_currency`.
/// - [`TransactionError::Savings`] if `current_saved_minor < 0` or `target_minor <= 0`.
/// - [`TransactionError::Validation`] if `raw_amount` fails integer parsing.
/// - [`TransactionError::NoteTooLong`] / [`TransactionError::InvalidNoteCharacters`] for invalid notes.
/// - [`TransactionError::InsufficientBalance`] if a withdrawal exceeds `current_saved_minor`.
/// - [`TransactionError::BalanceOverflow`] if a deposit would push balance above [`MAX_SAVED_MINOR`].
pub fn validate_transaction(
    raw_amount: &str,
    kind: TransactionKind,
    goal_currency: CurrencyCode,
    requested_currency: CurrencyCode,
    current_saved_minor: i64,
    target_minor: i64,
    raw_note: Option<&str>,
) -> Result<ValidatedTransaction, TransactionError> {
    if requested_currency != goal_currency {
        return Err(TransactionError::CurrencyMismatch {
            expected: goal_currency,
            actual: requested_currency,
        });
    }

    if current_saved_minor < 0 {
        return Err(TransactionError::Savings(SavingsError::NegativeSavedAmount));
    }
    if target_minor <= 0 {
        return Err(TransactionError::Savings(
            SavingsError::NonPositiveTargetAmount,
        ));
    }

    let parsed_amount = parse_target_amount(raw_amount, goal_currency)?;
    let normalized_note = validate_note(raw_note)?;

    let resulting_saved_minor = match kind {
        TransactionKind::Deposit => {
            let next = i128::from(current_saved_minor) + i128::from(parsed_amount.minor_units);
            if next > i128::from(MAX_SAVED_MINOR) {
                return Err(TransactionError::BalanceOverflow);
            }
            i64::try_from(next).map_err(|_| TransactionError::BalanceOverflow)?
        }
        TransactionKind::Withdrawal => {
            if parsed_amount.minor_units > current_saved_minor {
                return Err(TransactionError::InsufficientBalance {
                    available_minor: current_saved_minor,
                    requested_minor: parsed_amount.minor_units,
                });
            }
            let next = i128::from(current_saved_minor) - i128::from(parsed_amount.minor_units);
            i64::try_from(next).map_err(|_| TransactionError::BalanceOverflow)?
        }
    };

    let resulting_progress =
        calculate_goal_progress(resulting_saved_minor, target_minor, goal_currency)?;

    Ok(ValidatedTransaction {
        kind,
        amount_minor: parsed_amount.minor_units,
        currency: goal_currency,
        normalized_note,
        resulting_saved_minor,
        resulting_progress,
    })
}

/// Replays a goal's chronological (oldest-first) ledger entries to derive the
/// authoritative saved balance and [`GoalProgressSnapshot`].
///
/// # Errors
/// - [`TransactionError::Savings`] if `target_minor <= 0`.
/// - [`TransactionError::InvalidLedgerEntry`] if any entry has an empty ID, non-positive
///   amount, or empty `reversed_transaction_id`.
/// - [`TransactionError::GoalIdMismatch`] if any entry's `goal_id != goal_id`.
/// - [`TransactionError::CurrencyMismatch`] if any entry's `currency != goal_currency`.
/// - [`TransactionError::DuplicateReversal`] if two entries reverse the same transaction ID.
/// - [`TransactionError::InsufficientBalance`] if any withdrawal makes running balance negative.
/// - [`TransactionError::BalanceOverflow`] if running balance exceeds [`MAX_SAVED_MINOR`].
pub fn replay_goal_ledger(
    goal_id: &str,
    target_minor: i64,
    goal_currency: CurrencyCode,
    entries: &[LedgerEntry],
) -> Result<GoalProgressSnapshot, TransactionError> {
    if target_minor <= 0 {
        return Err(TransactionError::Savings(
            SavingsError::NonPositiveTargetAmount,
        ));
    }

    let mut balance: i128 = 0;
    let mut reversed_ids: HashSet<&str> = HashSet::new();

    for entry in entries {
        if entry.id.trim().is_empty() || entry.amount_minor <= 0 {
            return Err(TransactionError::InvalidLedgerEntry);
        }
        if entry.goal_id != goal_id {
            return Err(TransactionError::GoalIdMismatch);
        }
        if entry.currency != goal_currency {
            return Err(TransactionError::CurrencyMismatch {
                expected: goal_currency,
                actual: entry.currency,
            });
        }
        if let Some(ref reversed_id) = entry.reversed_transaction_id {
            if reversed_id.trim().is_empty() {
                return Err(TransactionError::InvalidLedgerEntry);
            }
            if !reversed_ids.insert(reversed_id.as_str()) {
                return Err(TransactionError::DuplicateReversal);
            }
        }

        match entry.kind {
            TransactionKind::Deposit => {
                balance = balance
                    .checked_add(i128::from(entry.amount_minor))
                    .ok_or(TransactionError::BalanceOverflow)?;
                if balance > i128::from(MAX_SAVED_MINOR) {
                    return Err(TransactionError::BalanceOverflow);
                }
            }
            TransactionKind::Withdrawal => {
                if i128::from(entry.amount_minor) > balance {
                    let available_minor = i64::try_from(balance).unwrap_or(0);
                    return Err(TransactionError::InsufficientBalance {
                        available_minor,
                        requested_minor: entry.amount_minor,
                    });
                }
                balance -= i128::from(entry.amount_minor);
            }
        }
    }

    let saved_minor = i64::try_from(balance).map_err(|_| TransactionError::BalanceOverflow)?;
    Ok(calculate_goal_progress(
        saved_minor,
        target_minor,
        goal_currency,
    )?)
}

/// Plans a compensating reversal entry for `target_transaction_id` after verifying
/// the full ledger history and balance constraints.
///
/// # Errors
/// - Any error returned by [`replay_goal_ledger`].
/// - [`TransactionError::TransactionNotFound`] if `target_transaction_id` is absent.
/// - [`TransactionError::CannotReverseReversal`] if the target entry is itself a reversal.
/// - [`TransactionError::DuplicateReversal`] if the target entry was already reversed.
/// - [`TransactionError::InsufficientBalance`] if reversing a deposit would drop balance below `0`.
/// - [`TransactionError::BalanceOverflow`] if reversing a withdrawal would exceed [`MAX_SAVED_MINOR`].
pub fn plan_transaction_reversal(
    goal_id: &str,
    target_minor: i64,
    goal_currency: CurrencyCode,
    entries: &[LedgerEntry],
    target_transaction_id: &str,
) -> Result<ReversalPlan, TransactionError> {
    let current_snapshot = replay_goal_ledger(goal_id, target_minor, goal_currency, entries)?;
    let current_saved_minor = current_snapshot.saved_minor;

    let target = entries
        .iter()
        .find(|entry| entry.id == target_transaction_id)
        .ok_or(TransactionError::TransactionNotFound)?;

    if target.reversed_transaction_id.is_some() {
        return Err(TransactionError::CannotReverseReversal);
    }

    if entries
        .iter()
        .any(|entry| entry.reversed_transaction_id.as_deref() == Some(target_transaction_id))
    {
        return Err(TransactionError::DuplicateReversal);
    }

    let reversal_kind = target.kind.opposite();
    let resulting_saved_minor = match reversal_kind {
        TransactionKind::Withdrawal => {
            if target.amount_minor > current_saved_minor {
                return Err(TransactionError::InsufficientBalance {
                    available_minor: current_saved_minor,
                    requested_minor: target.amount_minor,
                });
            }
            i64::try_from(i128::from(current_saved_minor) - i128::from(target.amount_minor))
                .map_err(|_| TransactionError::BalanceOverflow)?
        }
        TransactionKind::Deposit => {
            let next = i128::from(current_saved_minor) + i128::from(target.amount_minor);
            if next > i128::from(MAX_SAVED_MINOR) {
                return Err(TransactionError::BalanceOverflow);
            }
            i64::try_from(next).map_err(|_| TransactionError::BalanceOverflow)?
        }
    };

    let resulting_progress =
        calculate_goal_progress(resulting_saved_minor, target_minor, goal_currency)?;

    Ok(ReversalPlan {
        reversal_kind,
        amount_minor: target.amount_minor,
        currency: goal_currency,
        target_transaction_id: target.id.clone(),
        resulting_saved_minor,
        resulting_progress,
    })
}

#[cfg(test)]
mod tests {
    use super::{
        plan_transaction_reversal, replay_goal_ledger, validate_note, validate_transaction,
        LedgerEntry, TransactionError, TransactionKind, MAX_SAVED_MINOR,
        MAX_TRANSACTION_NOTE_CHARS,
    };
    use crate::engine::currency::CurrencyCode;
    use crate::engine::progress::MAX_CLAMPED_PROGRESS_BPS;
    use crate::engine::validation::ValidationError;

    fn make_entry(
        id: &str,
        goal_id: &str,
        kind: TransactionKind,
        amount_minor: i64,
        currency: CurrencyCode,
        reversed_transaction_id: Option<&str>,
    ) -> LedgerEntry {
        LedgerEntry {
            id: id.to_string(),
            goal_id: goal_id.to_string(),
            kind,
            amount_minor,
            currency,
            reversed_transaction_id: reversed_transaction_id.map(str::to_string),
        }
    }

    #[test]
    fn empty_ledger_yields_zero_balance() {
        let snapshot = replay_goal_ledger("goal-1", 17_000_000, CurrencyCode::Uzs, &[])
            .expect("empty ledger should succeed");
        assert_eq!(snapshot.saved_minor, 0);
        assert_eq!(snapshot.remaining_minor, 17_000_000);
        assert_eq!(snapshot.overfunded_minor, 0);
        assert_eq!(snapshot.raw_progress_bps, 0);
        assert_eq!(snapshot.clamped_progress_bps, 0);
        assert!(!snapshot.is_completed);
        assert!(!snapshot.is_overfunded);
    }

    #[test]
    fn single_and_multiple_deposits_and_withdrawals_replay_accurately() {
        let one_deposit = [make_entry(
            "tx-1",
            "goal-1",
            TransactionKind::Deposit,
            4_250_000,
            CurrencyCode::Uzs,
            None,
        )];
        let snap_one = replay_goal_ledger("goal-1", 17_000_000, CurrencyCode::Uzs, &one_deposit)
            .expect("single deposit should succeed");
        assert_eq!(snap_one.saved_minor, 4_250_000);
        assert_eq!(snap_one.remaining_minor, 12_750_000);
        assert_eq!(snap_one.raw_progress_bps, 2_500);

        let multi_entries = [
            make_entry(
                "tx-1",
                "goal-1",
                TransactionKind::Deposit,
                4_250_000,
                CurrencyCode::Uzs,
                None,
            ),
            make_entry(
                "tx-2",
                "goal-1",
                TransactionKind::Deposit,
                5_750_000,
                CurrencyCode::Uzs,
                None,
            ),
            make_entry(
                "tx-3",
                "goal-1",
                TransactionKind::Withdrawal,
                1_500_000,
                CurrencyCode::Uzs,
                None,
            ),
        ];
        let snap_multi =
            replay_goal_ledger("goal-1", 17_000_000, CurrencyCode::Uzs, &multi_entries)
                .expect("multiple deposits and withdrawal should succeed");
        assert_eq!(snap_multi.saved_minor, 8_500_000);
        assert_eq!(snap_multi.remaining_minor, 8_500_000);
        assert_eq!(snap_multi.raw_progress_bps, 5_000);
        assert_eq!(snap_multi.clamped_progress_bps, 5_000);
    }

    #[test]
    fn withdrawal_exceeding_balance_is_rejected() {
        let err = validate_transaction(
            "500 001",
            TransactionKind::Withdrawal,
            CurrencyCode::Uzs,
            CurrencyCode::Uzs,
            500_000,
            17_000_000,
            None,
        )
        .expect_err("withdrawal exceeding balance must fail");
        assert_eq!(
            err,
            TransactionError::InsufficientBalance {
                available_minor: 500_000,
                requested_minor: 500_001,
            }
        );
        assert_eq!(err.to_string(), "Нельзя забрать больше накопленного");

        let bad_ledger = [
            make_entry(
                "tx-1",
                "goal-1",
                TransactionKind::Deposit,
                100_000,
                CurrencyCode::Uzs,
                None,
            ),
            make_entry(
                "tx-2",
                "goal-1",
                TransactionKind::Withdrawal,
                150_000,
                CurrencyCode::Uzs,
                None,
            ),
        ];
        assert_eq!(
            replay_goal_ledger("goal-1", 1_000_000, CurrencyCode::Uzs, &bad_ledger),
            Err(TransactionError::InsufficientBalance {
                available_minor: 100_000,
                requested_minor: 150_000,
            })
        );
    }

    #[test]
    fn zero_and_negative_inputs_are_rejected() {
        assert_eq!(
            validate_transaction(
                "0",
                TransactionKind::Deposit,
                CurrencyCode::Uzs,
                CurrencyCode::Uzs,
                0,
                1_000_000,
                None,
            ),
            Err(TransactionError::Validation(ValidationError::ZeroAmount))
        );
        assert_eq!(
            validate_transaction(
                "-500",
                TransactionKind::Deposit,
                CurrencyCode::Uzs,
                CurrencyCode::Uzs,
                0,
                1_000_000,
                None,
            ),
            Err(TransactionError::Validation(
                ValidationError::NegativeAmount
            ))
        );
    }

    #[test]
    fn fully_funded_and_overfunded_goals_via_transactions() {
        let funded = validate_transaction(
            "12 750 000",
            TransactionKind::Deposit,
            CurrencyCode::Uzs,
            CurrencyCode::Uzs,
            4_250_000,
            17_000_000,
            Some("Финальный взнос"),
        )
        .expect("exact funding should succeed");
        assert_eq!(funded.resulting_saved_minor, 17_000_000);
        assert_eq!(funded.resulting_progress.remaining_minor, 0);
        assert_eq!(funded.resulting_progress.overfunded_minor, 0);
        assert_eq!(funded.resulting_progress.raw_progress_bps, 10_000);
        assert_eq!(
            funded.resulting_progress.clamped_progress_bps,
            MAX_CLAMPED_PROGRESS_BPS
        );
        assert!(funded.resulting_progress.is_completed);
        assert!(!funded.resulting_progress.is_overfunded);

        let overfunded = validate_transaction(
            "1 000 000",
            TransactionKind::Deposit,
            CurrencyCode::Uzs,
            CurrencyCode::Uzs,
            17_000_000,
            17_000_000,
            None,
        )
        .expect("overfunding should succeed");
        assert_eq!(overfunded.resulting_saved_minor, 18_000_000);
        assert_eq!(overfunded.resulting_progress.remaining_minor, 0);
        assert_eq!(overfunded.resulting_progress.overfunded_minor, 1_000_000);
        assert!(overfunded.resulting_progress.raw_progress_bps > 10_000);
        assert_eq!(
            overfunded.resulting_progress.clamped_progress_bps,
            MAX_CLAMPED_PROGRESS_BPS
        );
        assert!(overfunded.resulting_progress.is_completed);
        assert!(overfunded.resulting_progress.is_overfunded);
    }

    #[test]
    fn large_values_and_max_saved_minor_overflow_protection() {
        let exact_max = validate_transaction(
            "1",
            TransactionKind::Deposit,
            CurrencyCode::Uzs,
            CurrencyCode::Uzs,
            MAX_SAVED_MINOR - 1,
            MAX_SAVED_MINOR,
            None,
        )
        .expect("reaching MAX_SAVED_MINOR exactly should succeed");
        assert_eq!(exact_max.resulting_saved_minor, MAX_SAVED_MINOR);
        assert!(exact_max.resulting_progress.is_completed);

        let overflow = validate_transaction(
            "2",
            TransactionKind::Deposit,
            CurrencyCode::Uzs,
            CurrencyCode::Uzs,
            MAX_SAVED_MINOR - 1,
            MAX_SAVED_MINOR,
            None,
        )
        .expect_err("exceeding MAX_SAVED_MINOR must fail");
        assert_eq!(overflow, TransactionError::BalanceOverflow);
        assert_eq!(
            overflow.to_string(),
            "Итоговый баланс превышает допустимый лимит"
        );
    }

    #[test]
    fn currency_mismatch_returns_stage_04_message() {
        let err = validate_transaction(
            "100.00",
            TransactionKind::Deposit,
            CurrencyCode::Uzs,
            CurrencyCode::Usd,
            0,
            17_000_000,
            None,
        )
        .expect_err("UZS goal + USD deposit must fail");
        assert_eq!(
            err,
            TransactionError::CurrencyMismatch {
                expected: CurrencyCode::Uzs,
                actual: CurrencyCode::Usd,
            }
        );
        assert_eq!(
            err.to_string(),
            "Операции в другой валюте появятся на Этапе 04 (валюта цели: UZS)"
        );
    }

    #[test]
    fn note_validation_rules() {
        assert_eq!(validate_note(None), Ok(None));
        assert_eq!(validate_note(Some("   \t  ")), Ok(None));
        assert_eq!(
            validate_note(Some("  Зарплата за ноябрь  ")),
            Ok(Some("Зарплата за ноябрь".to_string()))
        );

        let exact_limit = "Ф".repeat(MAX_TRANSACTION_NOTE_CHARS);
        assert_eq!(
            validate_note(Some(&exact_limit)),
            Ok(Some(exact_limit.clone()))
        );

        let too_long = "Ф".repeat(MAX_TRANSACTION_NOTE_CHARS + 1);
        let err = validate_note(Some(&too_long)).expect_err("121 chars must fail");
        assert_eq!(
            err,
            TransactionError::NoteTooLong {
                max_chars: MAX_TRANSACTION_NOTE_CHARS,
                actual_chars: MAX_TRANSACTION_NOTE_CHARS + 1,
            }
        );
        assert_eq!(
            err.to_string(),
            "Заметка слишком длинная: 121 из 120 символов"
        );

        assert_eq!(
            validate_note(Some("Строка 1\nСтрока 2")),
            Err(TransactionError::InvalidNoteCharacters)
        );
    }

    #[test]
    fn reversal_planning_covers_deposit_withdrawal_and_guards() {
        let entries = vec![
            make_entry(
                "tx-1",
                "goal-1",
                TransactionKind::Deposit,
                5_000_000,
                CurrencyCode::Uzs,
                None,
            ),
            make_entry(
                "tx-2",
                "goal-1",
                TransactionKind::Withdrawal,
                1_000_000,
                CurrencyCode::Uzs,
                None,
            ),
        ];

        // Reversing a withdrawal produces a Deposit and restores 1_000_000.
        let rev_withdrawal =
            plan_transaction_reversal("goal-1", 10_000_000, CurrencyCode::Uzs, &entries, "tx-2")
                .expect("reversing withdrawal should succeed");
        assert_eq!(rev_withdrawal.reversal_kind, TransactionKind::Deposit);
        assert_eq!(rev_withdrawal.amount_minor, 1_000_000);
        assert_eq!(rev_withdrawal.target_transaction_id, "tx-2");
        assert_eq!(rev_withdrawal.resulting_saved_minor, 5_000_000);
        assert_eq!(rev_withdrawal.resulting_progress.raw_progress_bps, 5_000);

        // Reversing tx-1 (5_000_000 deposit) when current balance is 4_000_000 must fail.
        let insufficient =
            plan_transaction_reversal("goal-1", 10_000_000, CurrencyCode::Uzs, &entries, "tx-1")
                .expect_err("reversing deposit larger than current balance must fail");
        assert_eq!(
            insufficient,
            TransactionError::InsufficientBalance {
                available_minor: 4_000_000,
                requested_minor: 5_000_000,
            }
        );

        // Append the withdrawal reversal, now balance is 5_000_000 -> reversing tx-1 succeeds.
        let mut with_rev = entries;
        with_rev.push(make_entry(
            "tx-3",
            "goal-1",
            TransactionKind::Deposit,
            1_000_000,
            CurrencyCode::Uzs,
            Some("tx-2"),
        ));

        let rev_deposit =
            plan_transaction_reversal("goal-1", 10_000_000, CurrencyCode::Uzs, &with_rev, "tx-1")
                .expect("reversing deposit when balance is sufficient should succeed");
        assert_eq!(rev_deposit.reversal_kind, TransactionKind::Withdrawal);
        assert_eq!(rev_deposit.resulting_saved_minor, 0);
        assert_eq!(rev_deposit.resulting_progress.raw_progress_bps, 0);

        // Blocking double reversal of tx-2.
        assert_eq!(
            plan_transaction_reversal("goal-1", 10_000_000, CurrencyCode::Uzs, &with_rev, "tx-2"),
            Err(TransactionError::DuplicateReversal)
        );

        // Blocking reversing a reversal (tx-3).
        assert_eq!(
            plan_transaction_reversal("goal-1", 10_000_000, CurrencyCode::Uzs, &with_rev, "tx-3"),
            Err(TransactionError::CannotReverseReversal)
        );

        // Missing transaction ID.
        assert_eq!(
            plan_transaction_reversal("goal-1", 10_000_000, CurrencyCode::Uzs, &with_rev, "tx-999"),
            Err(TransactionError::TransactionNotFound)
        );
    }
}
