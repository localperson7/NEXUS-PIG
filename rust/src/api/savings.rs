//! Synchronous `flutter_rust_bridge` API for savings progress calculations.

use crate::engine::{
    calculate_goal_progress, calculate_portfolio_summary, CurrencyCode, GoalInput,
    GoalProgressSnapshot, PortfolioSummarySnapshot,
};

const DEMO_FEATURED_SAVED_MINOR: i64 = 4_250_000;
const DEMO_FEATURED_TARGET_MINOR: i64 = 17_000_000;

/// FFI-friendly currency representation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CurrencyDto {
    /// Uzbekistan Som (0 decimal places).
    Uzs,
    /// United States Dollar (2 decimal places).
    Usd,
    /// Euro (2 decimal places).
    Eur,
}

impl From<CurrencyDto> for CurrencyCode {
    fn from(value: CurrencyDto) -> Self {
        match value {
            CurrencyDto::Uzs => Self::Uzs,
            CurrencyDto::Usd => Self::Usd,
            CurrencyDto::Eur => Self::Eur,
        }
    }
}

impl From<CurrencyCode> for CurrencyDto {
    fn from(value: CurrencyCode) -> Self {
        match value {
            CurrencyCode::Uzs => Self::Uzs,
            CurrencyCode::Usd => Self::Usd,
            CurrencyCode::Eur => Self::Eur,
        }
    }
}

/// FFI-friendly input representing a single savings goal.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GoalInputDto {
    /// Target amount in minor units.
    pub target_minor: i64,
    /// Saved amount in minor units.
    pub saved_minor: i64,
    /// Goal currency.
    pub currency: CurrencyDto,
}

impl From<GoalInputDto> for GoalInput {
    fn from(value: GoalInputDto) -> Self {
        Self {
            target_minor: value.target_minor,
            saved_minor: value.saved_minor,
            currency: value.currency.into(),
        }
    }
}

/// FFI-friendly progress snapshot for a single savings goal.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GoalProgressDto {
    /// Currency of all monetary fields.
    pub currency: CurrencyDto,
    /// Target amount in minor units.
    pub target_minor: i64,
    /// Saved amount in minor units.
    pub saved_minor: i64,
    /// Remaining amount in minor units (`0` if completed).
    pub remaining_minor: i64,
    /// Overfunded amount in minor units (`0` unless `saved_minor > target_minor`).
    pub overfunded_minor: i64,
    /// Unclamped progress in basis points (`10_000` = 100.00%).
    pub raw_progress_bps: u64,
    /// Progress clamped to `0..=10_000` basis points.
    pub clamped_progress_bps: u32,
    /// Whether `saved_minor >= target_minor`.
    pub is_completed: bool,
    /// Whether `saved_minor > target_minor`.
    pub is_overfunded: bool,
}

impl From<GoalProgressSnapshot> for GoalProgressDto {
    fn from(value: GoalProgressSnapshot) -> Self {
        Self {
            currency: value.currency.into(),
            target_minor: value.target_minor,
            saved_minor: value.saved_minor,
            remaining_minor: value.remaining_minor,
            overfunded_minor: value.overfunded_minor,
            raw_progress_bps: value.raw_progress_bps,
            clamped_progress_bps: value.clamped_progress_bps,
            is_completed: value.is_completed,
            is_overfunded: value.is_overfunded,
        }
    }
}

/// FFI-friendly aggregated progress snapshot for a portfolio of goals.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PortfolioSummaryDto {
    /// Shared portfolio currency.
    pub currency: CurrencyDto,
    /// Number of goals in the portfolio.
    pub goal_count: u32,
    /// Sum of saved minor units across all goals.
    pub total_saved_minor: i64,
    /// Sum of target minor units across all goals.
    pub total_target_minor: i64,
    /// Sum of per-goal remaining minor units.
    pub total_remaining_minor: i64,
    /// Sum of per-goal overfunded minor units.
    pub total_overfunded_minor: i64,
    /// Portfolio progress clamped to `0..=10_000` basis points.
    pub clamped_progress_bps: u32,
    /// Unclamped portfolio progress in basis points (`10_000` = 100.00%).
    pub raw_progress_bps: u64,
}

impl From<PortfolioSummarySnapshot> for PortfolioSummaryDto {
    fn from(value: PortfolioSummarySnapshot) -> Self {
        Self {
            currency: value.currency.into(),
            goal_count: value.goal_count,
            total_saved_minor: value.total_saved_minor,
            total_target_minor: value.total_target_minor,
            total_remaining_minor: value.total_remaining_minor,
            total_overfunded_minor: value.total_overfunded_minor,
            clamped_progress_bps: value.clamped_progress_bps,
            raw_progress_bps: value.raw_progress_bps,
        }
    }
}

/// Computes exact progress for a single savings goal.
///
/// # Errors
/// Returns a human-readable error message when inputs are invalid or overflow occurs.
#[flutter_rust_bridge::frb(sync)]
pub fn compute_goal_progress(
    saved_minor: i64,
    target_minor: i64,
    currency: CurrencyDto,
) -> Result<GoalProgressDto, String> {
    calculate_goal_progress(saved_minor, target_minor, currency.into())
        .map(GoalProgressDto::from)
        .map_err(|err| err.to_string())
}

/// Computes exact aggregated progress for a list of savings goals.
///
/// # Errors
/// Returns a human-readable error message when the portfolio is empty, currencies
/// do not match, any goal is invalid, or an integer overflow occurs.
#[flutter_rust_bridge::frb(sync)]
pub fn compute_portfolio_summary(
    goals: Vec<GoalInputDto>,
    currency: CurrencyDto,
) -> Result<PortfolioSummaryDto, String> {
    let inputs: Vec<GoalInput> = goals.into_iter().map(GoalInput::from).collect();
    calculate_portfolio_summary(&inputs, currency.into())
        .map(PortfolioSummaryDto::from)
        .map_err(|err| err.to_string())
}

/// Returns the calculated progress for the featured demo goal:
/// Google Pixel 11 Pro (saved `4_250_000` UZS / target `17_000_000` UZS).
#[flutter_rust_bridge::frb(sync)]
#[must_use]
pub fn demo_featured_goal_progress() -> GoalProgressDto {
    let snapshot = calculate_goal_progress(
        DEMO_FEATURED_SAVED_MINOR,
        DEMO_FEATURED_TARGET_MINOR,
        CurrencyCode::Uzs,
    )
    .expect("featured demo goal constants are always valid");
    GoalProgressDto::from(snapshot)
}

/// Returns the semantic version of the Rust calculation engine crate.
#[flutter_rust_bridge::frb(sync)]
#[must_use]
pub fn engine_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

#[cfg(test)]
mod tests {
    use super::{
        compute_goal_progress, compute_portfolio_summary, demo_featured_goal_progress,
        engine_version, CurrencyDto, GoalInputDto,
    };

    #[test]
    fn demo_featured_goal_matches_expected_pixel_11_pro_numbers() {
        let dto = demo_featured_goal_progress();
        assert_eq!(dto.currency, CurrencyDto::Uzs);
        assert_eq!(dto.saved_minor, 4_250_000);
        assert_eq!(dto.target_minor, 17_000_000);
        assert_eq!(dto.remaining_minor, 12_750_000);
        assert_eq!(dto.overfunded_minor, 0);
        assert_eq!(dto.raw_progress_bps, 2_500);
        assert_eq!(dto.clamped_progress_bps, 2_500);
        assert!(!dto.is_completed);
        assert!(!dto.is_overfunded);
    }

    #[test]
    fn api_compute_functions_round_trip() {
        let goal =
            compute_goal_progress(50_000, 100_000, CurrencyDto::Usd).expect("valid USD goal");
        assert_eq!(goal.raw_progress_bps, 5_000);
        assert_eq!(goal.remaining_minor, 50_000);

        let err = compute_goal_progress(-10, 100, CurrencyDto::Eur);
        assert!(err.is_err());

        let summary = compute_portfolio_summary(
            vec![
                GoalInputDto {
                    target_minor: 100_000,
                    saved_minor: 50_000,
                    currency: CurrencyDto::Usd,
                },
                GoalInputDto {
                    target_minor: 100_000,
                    saved_minor: 100_000,
                    currency: CurrencyDto::Usd,
                },
            ],
            CurrencyDto::Usd,
        )
        .expect("valid USD portfolio");
        assert_eq!(summary.goal_count, 2);
        assert_eq!(summary.total_saved_minor, 150_000);
        assert_eq!(summary.total_target_minor, 200_000);
        assert_eq!(summary.total_remaining_minor, 50_000);
        assert_eq!(summary.total_overfunded_minor, 0);
        assert_eq!(summary.raw_progress_bps, 7_500);
        assert_eq!(summary.clamped_progress_bps, 7_500);

        assert_eq!(engine_version(), "0.1.0");
    }
}
