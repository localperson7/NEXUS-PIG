//! Synchronous `flutter_rust_bridge` API for savings progress calculations.

use crate::engine::{
    calculate_goal_progress, calculate_portfolio_summary, parse_target_amount, validate_goal_name,
    CurrencyCode, GoalInput, GoalProgressSnapshot, PortfolioSummarySnapshot,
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

/// FFI-friendly metadata describing a supported currency.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CurrencyMetadataDto {
    /// Currency identifier.
    pub currency: CurrencyDto,
    /// Uppercase ISO-4217 currency code (e.g., `"UZS"`, `"USD"`, `"EUR"`).
    pub code: String,
    /// Display symbol (e.g., `"so'm"`, `"$"`, `"€"`).
    pub symbol: String,
    /// Number of decimal places for minor units (`0` for UZS, `2` for USD/EUR).
    pub decimal_places: u8,
}

/// FFI-friendly result of validating and previewing a new goal in Goal Studio.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NewGoalValidationDto {
    /// Trimmed and validated goal name.
    pub normalized_name: String,
    /// Parsed target amount in integer minor units.
    pub target_minor: i64,
    /// Goal currency.
    pub currency: CurrencyDto,
    /// Initial progress snapshot computed with `saved_minor = 0`.
    pub initial_progress: GoalProgressDto,
}

/// Returns display and precision metadata for a supported currency.
#[flutter_rust_bridge::frb(sync)]
#[must_use]
pub fn currency_metadata(currency: CurrencyDto) -> CurrencyMetadataDto {
    let code: CurrencyCode = currency.into();
    CurrencyMetadataDto {
        currency,
        code: code.code().to_string(),
        symbol: code.symbol().to_string(),
        decimal_places: code.decimal_places(),
    }
}

/// Validates and normalizes a savings goal name.
///
/// # Errors
/// Returns a localized Russian error message when the name is empty, too long,
/// or contains control characters.
#[flutter_rust_bridge::frb(sync)]
pub fn validate_goal_name_api(raw_name: String) -> Result<String, String> {
    validate_goal_name(&raw_name).map_err(|err| err.to_string())
}

/// Parses a user-entered target amount string into integer minor units.
///
/// # Errors
/// Returns a localized Russian error message when the input is empty, negative,
/// zero, malformed, has disallowed decimal places, or exceeds the limit.
#[flutter_rust_bridge::frb(sync)]
pub fn parse_target_amount_api(raw_input: String, currency: CurrencyDto) -> Result<i64, String> {
    parse_target_amount(&raw_input, currency.into())
        .map(|amount| amount.minor_units)
        .map_err(|err| err.to_string())
}

/// Validates a new goal's name and target amount and returns its initial progress
/// preview (`saved_minor = 0`).
///
/// # Errors
/// Returns a localized Russian error message if validation or progress calculation fails.
#[flutter_rust_bridge::frb(sync)]
pub fn validate_and_preview_new_goal(
    raw_name: String,
    raw_target_amount: String,
    currency: CurrencyDto,
) -> Result<NewGoalValidationDto, String> {
    let normalized_name = validate_goal_name(&raw_name).map_err(|err| err.to_string())?;
    let currency_code: CurrencyCode = currency.into();
    let parsed_amount =
        parse_target_amount(&raw_target_amount, currency_code).map_err(|err| err.to_string())?;
    let initial_snapshot = calculate_goal_progress(0, parsed_amount.minor_units, currency_code)
        .map_err(|err| err.to_string())?;

    Ok(NewGoalValidationDto {
        normalized_name,
        target_minor: parsed_amount.minor_units,
        currency,
        initial_progress: GoalProgressDto::from(initial_snapshot),
    })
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
        compute_goal_progress, compute_portfolio_summary, currency_metadata,
        demo_featured_goal_progress, engine_version, parse_target_amount_api,
        validate_and_preview_new_goal, validate_goal_name_api, CurrencyDto, GoalInputDto,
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

    #[test]
    fn currency_metadata_and_validation_apis_work() {
        let uzs = currency_metadata(CurrencyDto::Uzs);
        assert_eq!(uzs.currency, CurrencyDto::Uzs);
        assert_eq!(uzs.code, "UZS");
        assert_eq!(uzs.symbol, "so'm");
        assert_eq!(uzs.decimal_places, 0);

        let usd = currency_metadata(CurrencyDto::Usd);
        assert_eq!(usd.code, "USD");
        assert_eq!(usd.symbol, "$");
        assert_eq!(usd.decimal_places, 2);

        let eur = currency_metadata(CurrencyDto::Eur);
        assert_eq!(eur.code, "EUR");
        assert_eq!(eur.symbol, "€");
        assert_eq!(eur.decimal_places, 2);

        assert_eq!(
            validate_goal_name_api("  MacBook Pro  ".to_string()),
            Ok("MacBook Pro".to_string())
        );
        assert!(validate_goal_name_api("   ".to_string()).is_err());

        assert_eq!(
            parse_target_amount_api("17 000 000".to_string(), CurrencyDto::Uzs),
            Ok(17_000_000)
        );
        assert_eq!(
            parse_target_amount_api("1 250,05".to_string(), CurrencyDto::Eur),
            Ok(125_005)
        );
        assert!(parse_target_amount_api("100.00".to_string(), CurrencyDto::Uzs).is_err());
    }

    #[test]
    fn validate_and_preview_new_goal_returns_zero_saved_snapshot() {
        let preview = validate_and_preview_new_goal(
            "  Google Pixel 11 Pro  ".to_string(),
            "17 000 000".to_string(),
            CurrencyDto::Uzs,
        )
        .expect("valid new goal should produce preview");

        assert_eq!(preview.normalized_name, "Google Pixel 11 Pro");
        assert_eq!(preview.target_minor, 17_000_000);
        assert_eq!(preview.currency, CurrencyDto::Uzs);
        assert_eq!(preview.initial_progress.saved_minor, 0);
        assert_eq!(preview.initial_progress.target_minor, 17_000_000);
        assert_eq!(preview.initial_progress.remaining_minor, 17_000_000);
        assert_eq!(preview.initial_progress.overfunded_minor, 0);
        assert_eq!(preview.initial_progress.raw_progress_bps, 0);
        assert_eq!(preview.initial_progress.clamped_progress_bps, 0);
        assert!(!preview.initial_progress.is_completed);
        assert!(!preview.initial_progress.is_overfunded);

        let bad_name =
            validate_and_preview_new_goal("".to_string(), "1 000".to_string(), CurrencyDto::Usd);
        assert!(bad_name.is_err());

        let bad_amount = validate_and_preview_new_goal(
            "Ноутбук".to_string(),
            "12.345".to_string(),
            CurrencyDto::Usd,
        );
        assert!(bad_amount.is_err());
    }
}
