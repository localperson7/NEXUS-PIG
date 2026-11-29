//! Goal and portfolio savings progress calculations in exact integer arithmetic.

use std::error::Error;
use std::fmt;

use crate::engine::currency::CurrencyCode;

/// Basis points representing 100.00% (`10_000 bps = 100.00%`).
pub const BASIS_POINTS_SCALE: u128 = 10_000;

/// Upper bound for visualization-clamped progress in basis points (`100.00%`).
pub const MAX_CLAMPED_PROGRESS_BPS: u32 = 10_000;

/// Domain errors returned by savings calculation routines.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SavingsError {
    /// Saved amount was strictly negative (`< 0`).
    NegativeSavedAmount,
    /// Target amount was zero or negative (`<= 0`).
    NonPositiveTargetAmount,
    /// Two monetary values or a portfolio item used incompatible currencies.
    CurrencyMismatch,
    /// An intermediate or final integer calculation exceeded supported bounds.
    ArithmeticOverflow,
    /// Portfolio calculation received zero goals.
    EmptyPortfolio,
}

impl fmt::Display for SavingsError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NegativeSavedAmount => f.write_str("saved amount cannot be negative"),
            Self::NonPositiveTargetAmount => f.write_str("target amount must be greater than zero"),
            Self::CurrencyMismatch => f.write_str("currency mismatch across monetary values"),
            Self::ArithmeticOverflow => {
                f.write_str("arithmetic overflow during financial calculation")
            }
            Self::EmptyPortfolio => f.write_str("portfolio must contain at least one goal"),
        }
    }
}

impl Error for SavingsError {}

/// Input record representing a single savings goal for portfolio aggregation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GoalInput {
    /// Target amount in integer minor units (must be `> 0`).
    pub target_minor: i64,
    /// Saved amount in integer minor units (must be `>= 0`).
    pub saved_minor: i64,
    /// Currency of both `target_minor` and `saved_minor`.
    pub currency: CurrencyCode,
}

/// Exact integer snapshot of progress for a single savings goal.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GoalProgressSnapshot {
    /// Currency of all monetary fields in this snapshot.
    pub currency: CurrencyCode,
    /// Target amount in minor units.
    pub target_minor: i64,
    /// Saved amount in minor units.
    pub saved_minor: i64,
    /// Remaining amount needed to reach the target (`0` once completed).
    pub remaining_minor: i64,
    /// Excess amount saved beyond the target (`0` unless overfunded).
    pub overfunded_minor: i64,
    /// Unclamped progress in basis points (`10_000` = 100.00%), rounded half-up.
    ///
    /// Note: For very small non-zero savings where `saved / target < 0.00005`
    /// (< 0.005%), exact half-up rounding produces `0` bps.
    pub raw_progress_bps: u64,
    /// Progress clamped to `0..=10_000` bps for UI visualization.
    pub clamped_progress_bps: u32,
    /// `true` when `saved_minor >= target_minor`.
    pub is_completed: bool,
    /// `true` when `saved_minor > target_minor`.
    pub is_overfunded: bool,
}

/// Exact integer snapshot of aggregated progress across a homogeneous-currency portfolio.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PortfolioSummarySnapshot {
    /// Shared currency of all goals in the portfolio.
    pub currency: CurrencyCode,
    /// Number of goals included in the portfolio.
    pub goal_count: u32,
    /// Sum of saved minor units across all goals.
    pub total_saved_minor: i64,
    /// Sum of target minor units across all goals.
    pub total_target_minor: i64,
    /// Sum of per-goal remaining minor units (an overfunded goal does not mask
    /// remaining shortfalls on other goals).
    pub total_remaining_minor: i64,
    /// Sum of per-goal overfunded minor units.
    pub total_overfunded_minor: i64,
    /// Overall portfolio progress clamped to `0..=10_000` bps.
    pub clamped_progress_bps: u32,
    /// Overall unclamped portfolio progress in basis points (`10_000` = 100.00%),
    /// computed from `total_saved_minor / total_target_minor` with half-up rounding.
    pub raw_progress_bps: u64,
}

/// Computes `(raw_progress_bps, clamped_progress_bps)` using exact `u128`
/// half-up integer rounding: `(saved * 10_000 + target / 2) / target`.
///
/// If `saved > 0` and `saved / target < 0.00005` (< 0.005%), exact half-up
/// rounding returns `0` bps.
fn compute_progress_bps(saved: u128, target: u128) -> Result<(u64, u32), SavingsError> {
    let scaled = saved
        .checked_mul(BASIS_POINTS_SCALE)
        .ok_or(SavingsError::ArithmeticOverflow)?;
    let half_target = target / 2;
    let rounded = scaled
        .checked_add(half_target)
        .ok_or(SavingsError::ArithmeticOverflow)?
        / target;

    let raw_progress_bps = u64::try_from(rounded).map_err(|_| SavingsError::ArithmeticOverflow)?;
    let clamped_progress_bps = u32::try_from(rounded.min(u128::from(MAX_CLAMPED_PROGRESS_BPS)))
        .unwrap_or(MAX_CLAMPED_PROGRESS_BPS);

    Ok((raw_progress_bps, clamped_progress_bps))
}

/// Calculates the exact progress snapshot for a single savings goal.
///
/// # Errors
/// - [`SavingsError::NegativeSavedAmount`] if `saved_minor < 0`.
/// - [`SavingsError::NonPositiveTargetAmount`] if `target_minor <= 0`.
/// - [`SavingsError::ArithmeticOverflow`] if any intermediate value overflows.
pub fn calculate_goal_progress(
    saved_minor: i64,
    target_minor: i64,
    currency: CurrencyCode,
) -> Result<GoalProgressSnapshot, SavingsError> {
    if saved_minor < 0 {
        return Err(SavingsError::NegativeSavedAmount);
    }
    if target_minor <= 0 {
        return Err(SavingsError::NonPositiveTargetAmount);
    }

    let saved_i128 = i128::from(saved_minor);
    let target_i128 = i128::from(target_minor);

    let (remaining_i128, overfunded_i128) = if saved_i128 >= target_i128 {
        (0_i128, saved_i128 - target_i128)
    } else {
        (target_i128 - saved_i128, 0_i128)
    };

    let remaining_minor =
        i64::try_from(remaining_i128).map_err(|_| SavingsError::ArithmeticOverflow)?;
    let overfunded_minor =
        i64::try_from(overfunded_i128).map_err(|_| SavingsError::ArithmeticOverflow)?;

    let saved_u128 = u128::try_from(saved_minor).map_err(|_| SavingsError::ArithmeticOverflow)?;
    let target_u128 = u128::try_from(target_minor).map_err(|_| SavingsError::ArithmeticOverflow)?;
    let (raw_progress_bps, clamped_progress_bps) = compute_progress_bps(saved_u128, target_u128)?;

    Ok(GoalProgressSnapshot {
        currency,
        target_minor,
        saved_minor,
        remaining_minor,
        overfunded_minor,
        raw_progress_bps,
        clamped_progress_bps,
        is_completed: saved_minor >= target_minor,
        is_overfunded: saved_minor > target_minor,
    })
}

/// Aggregates progress across a slice of goals sharing a single [`CurrencyCode`].
///
/// # Errors
/// - [`SavingsError::EmptyPortfolio`] if `goals` is empty.
/// - [`SavingsError::CurrencyMismatch`] if any goal's currency differs from `currency`.
/// - [`SavingsError::NegativeSavedAmount`] or [`SavingsError::NonPositiveTargetAmount`]
///   if any goal has invalid amounts.
/// - [`SavingsError::ArithmeticOverflow`] if any aggregated sum exceeds `i64::MAX`
///   or goal count exceeds `u32::MAX`.
pub fn calculate_portfolio_summary(
    goals: &[GoalInput],
    currency: CurrencyCode,
) -> Result<PortfolioSummarySnapshot, SavingsError> {
    if goals.is_empty() {
        return Err(SavingsError::EmptyPortfolio);
    }

    let goal_count = u32::try_from(goals.len()).map_err(|_| SavingsError::ArithmeticOverflow)?;

    let mut total_saved_i128: i128 = 0;
    let mut total_target_i128: i128 = 0;
    let mut total_remaining_i128: i128 = 0;
    let mut total_overfunded_i128: i128 = 0;

    for goal in goals {
        if goal.currency != currency {
            return Err(SavingsError::CurrencyMismatch);
        }

        let snapshot = calculate_goal_progress(goal.saved_minor, goal.target_minor, goal.currency)?;
        total_saved_i128 = total_saved_i128
            .checked_add(i128::from(snapshot.saved_minor))
            .ok_or(SavingsError::ArithmeticOverflow)?;
        total_target_i128 = total_target_i128
            .checked_add(i128::from(snapshot.target_minor))
            .ok_or(SavingsError::ArithmeticOverflow)?;
        total_remaining_i128 = total_remaining_i128
            .checked_add(i128::from(snapshot.remaining_minor))
            .ok_or(SavingsError::ArithmeticOverflow)?;
        total_overfunded_i128 = total_overfunded_i128
            .checked_add(i128::from(snapshot.overfunded_minor))
            .ok_or(SavingsError::ArithmeticOverflow)?;
    }

    let total_saved_minor =
        i64::try_from(total_saved_i128).map_err(|_| SavingsError::ArithmeticOverflow)?;
    let total_target_minor =
        i64::try_from(total_target_i128).map_err(|_| SavingsError::ArithmeticOverflow)?;
    let total_remaining_minor =
        i64::try_from(total_remaining_i128).map_err(|_| SavingsError::ArithmeticOverflow)?;
    let total_overfunded_minor =
        i64::try_from(total_overfunded_i128).map_err(|_| SavingsError::ArithmeticOverflow)?;

    let total_saved_u128 =
        u128::try_from(total_saved_minor).map_err(|_| SavingsError::ArithmeticOverflow)?;
    let total_target_u128 =
        u128::try_from(total_target_minor).map_err(|_| SavingsError::ArithmeticOverflow)?;
    let (raw_progress_bps, clamped_progress_bps) =
        compute_progress_bps(total_saved_u128, total_target_u128)?;

    Ok(PortfolioSummarySnapshot {
        currency,
        goal_count,
        total_saved_minor,
        total_target_minor,
        total_remaining_minor,
        total_overfunded_minor,
        clamped_progress_bps,
        raw_progress_bps,
    })
}

#[cfg(test)]
mod tests {
    use super::{
        calculate_goal_progress, calculate_portfolio_summary, GoalInput, GoalProgressSnapshot,
        PortfolioSummarySnapshot, SavingsError, MAX_CLAMPED_PROGRESS_BPS,
    };
    use crate::engine::currency::CurrencyCode;

    #[test]
    fn zero_savings_progress() {
        let snapshot = calculate_goal_progress(0, 10_000_000, CurrencyCode::Uzs)
            .expect("zero savings with positive target should succeed");

        assert_eq!(
            snapshot,
            GoalProgressSnapshot {
                currency: CurrencyCode::Uzs,
                target_minor: 10_000_000,
                saved_minor: 0,
                remaining_minor: 10_000_000,
                overfunded_minor: 0,
                raw_progress_bps: 0,
                clamped_progress_bps: 0,
                is_completed: false,
                is_overfunded: false,
            }
        );
    }

    #[test]
    fn partial_progress_featured_google_pixel_11_pro() {
        let snapshot = calculate_goal_progress(4_250_000, 17_000_000, CurrencyCode::Uzs)
            .expect("featured goal calculation should succeed");

        assert_eq!(snapshot.currency, CurrencyCode::Uzs);
        assert_eq!(snapshot.saved_minor, 4_250_000);
        assert_eq!(snapshot.target_minor, 17_000_000);
        assert_eq!(snapshot.remaining_minor, 12_750_000);
        assert_eq!(snapshot.overfunded_minor, 0);
        assert_eq!(snapshot.raw_progress_bps, 2_500);
        assert_eq!(snapshot.clamped_progress_bps, 2_500);
        assert!(!snapshot.is_completed);
        assert!(!snapshot.is_overfunded);
    }

    #[test]
    fn half_up_rounding_and_sub_basis_point_behavior() {
        // 1 / 3 = 33.3333...% -> 3_333 bps
        let one_third = calculate_goal_progress(1, 3, CurrencyCode::Usd).expect("valid");
        assert_eq!(one_third.raw_progress_bps, 3_333);

        // 2 / 3 = 66.6666...% -> 6_667 bps (half-up)
        let two_thirds = calculate_goal_progress(2, 3, CurrencyCode::Usd).expect("valid");
        assert_eq!(two_thirds.raw_progress_bps, 6_667);

        // Exact half-way tie: 1 / 20_000 = 0.5 bps -> rounds half-up to 1 bps
        let half_bps = calculate_goal_progress(1, 20_000, CurrencyCode::Usd).expect("valid");
        assert_eq!(half_bps.raw_progress_bps, 1);

        // Strictly below 0.5 bps: 1 / 20_001 -> rounds to 0 bps
        let sub_half_bps = calculate_goal_progress(1, 20_001, CurrencyCode::Usd).expect("valid");
        assert_eq!(sub_half_bps.raw_progress_bps, 0);
    }

    #[test]
    fn fully_funded_goal() {
        let snapshot = calculate_goal_progress(50_000, 50_000, CurrencyCode::Usd)
            .expect("fully funded goal should succeed");

        assert_eq!(snapshot.remaining_minor, 0);
        assert_eq!(snapshot.overfunded_minor, 0);
        assert_eq!(snapshot.raw_progress_bps, 10_000);
        assert_eq!(snapshot.clamped_progress_bps, MAX_CLAMPED_PROGRESS_BPS);
        assert!(snapshot.is_completed);
        assert!(!snapshot.is_overfunded);
    }

    #[test]
    fn overfunded_goal() {
        let snapshot = calculate_goal_progress(125_000, 100_000, CurrencyCode::Eur)
            .expect("overfunded goal should succeed");

        assert_eq!(snapshot.remaining_minor, 0);
        assert_eq!(snapshot.overfunded_minor, 25_000);
        assert_eq!(snapshot.raw_progress_bps, 12_500);
        assert_eq!(snapshot.clamped_progress_bps, MAX_CLAMPED_PROGRESS_BPS);
        assert!(snapshot.is_completed);
        assert!(snapshot.is_overfunded);
    }

    #[test]
    fn invalid_goal_inputs_return_errors() {
        assert_eq!(
            calculate_goal_progress(-1, 1_000, CurrencyCode::Uzs),
            Err(SavingsError::NegativeSavedAmount)
        );
        assert_eq!(
            calculate_goal_progress(0, 0, CurrencyCode::Uzs),
            Err(SavingsError::NonPositiveTargetAmount)
        );
        assert_eq!(
            calculate_goal_progress(500, -100, CurrencyCode::Usd),
            Err(SavingsError::NonPositiveTargetAmount)
        );
    }

    #[test]
    fn large_numbers_without_overflow() {
        let half_max = i64::MAX / 2;
        let snapshot = calculate_goal_progress(half_max, i64::MAX, CurrencyCode::Uzs)
            .expect("i64::MAX / 2 of i64::MAX must not overflow");

        assert_eq!(snapshot.remaining_minor, i64::MAX - half_max);
        assert_eq!(snapshot.overfunded_minor, 0);
        assert_eq!(snapshot.raw_progress_bps, 5_000);
        assert_eq!(snapshot.clamped_progress_bps, 5_000);

        // Multi-trillion UZS scenario: 2.5 trillion saved out of 10 trillion target.
        let multi_trillion =
            calculate_goal_progress(2_500_000_000_000, 10_000_000_000_000, CurrencyCode::Uzs)
                .expect("multi-trillion UZS must not overflow");
        assert_eq!(multi_trillion.remaining_minor, 7_500_000_000_000);
        assert_eq!(multi_trillion.raw_progress_bps, 2_500);
        assert_eq!(multi_trillion.clamped_progress_bps, 2_500);
    }

    #[test]
    fn portfolio_summary_aggregates_correctly() {
        let goals = [
            GoalInput {
                target_minor: 17_000_000,
                saved_minor: 4_250_000,
                currency: CurrencyCode::Uzs,
            },
            GoalInput {
                target_minor: 3_000_000,
                saved_minor: 4_000_000,
                currency: CurrencyCode::Uzs,
            },
        ];

        let summary = calculate_portfolio_summary(&goals, CurrencyCode::Uzs)
            .expect("portfolio summary should succeed");

        assert_eq!(
            summary,
            PortfolioSummarySnapshot {
                currency: CurrencyCode::Uzs,
                goal_count: 2,
                total_saved_minor: 8_250_000,
                total_target_minor: 20_000_000,
                total_remaining_minor: 12_750_000,
                total_overfunded_minor: 1_000_000,
                clamped_progress_bps: 4_125,
                raw_progress_bps: 4_125,
            }
        );
    }

    #[test]
    fn portfolio_invalid_cases() {
        assert_eq!(
            calculate_portfolio_summary(&[], CurrencyCode::Uzs),
            Err(SavingsError::EmptyPortfolio)
        );

        let mismatched = [
            GoalInput {
                target_minor: 10_000,
                saved_minor: 5_000,
                currency: CurrencyCode::Usd,
            },
            GoalInput {
                target_minor: 10_000,
                saved_minor: 5_000,
                currency: CurrencyCode::Eur,
            },
        ];
        assert_eq!(
            calculate_portfolio_summary(&mismatched, CurrencyCode::Usd),
            Err(SavingsError::CurrencyMismatch)
        );

        let overflow_goals = [
            GoalInput {
                target_minor: i64::MAX,
                saved_minor: i64::MAX,
                currency: CurrencyCode::Uzs,
            },
            GoalInput {
                target_minor: 1,
                saved_minor: 1,
                currency: CurrencyCode::Uzs,
            },
        ];
        assert_eq!(
            calculate_portfolio_summary(&overflow_goals, CurrencyCode::Uzs),
            Err(SavingsError::ArithmeticOverflow)
        );
    }
}
