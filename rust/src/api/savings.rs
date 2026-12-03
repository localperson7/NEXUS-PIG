//! Synchronous `flutter_rust_bridge` API for savings progress calculations.

use crate::engine::{
    build_cbu_quoted_rate_pair, build_cbu_rate_pair, calculate_goal_progress,
    calculate_portfolio_summary, convert_goal_display, convert_minor_units, format_rate_display,
    parse_target_amount, plan_transaction_reversal, replay_goal_ledger,
    validate_cross_currency_deposit, validate_cross_currency_transaction, validate_goal_name,
    validate_transaction, ConvertedGoalDisplay, CurrencyCode, GoalInput, GoalProgressSnapshot,
    LedgerEntry, PortfolioSummarySnapshot, RationalRate, ReversalPlan, TransactionKind,
    ValidatedCrossCurrencyDeposit, ValidatedCrossCurrencyTransaction, ValidatedTransaction,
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
    /// Russian ruble (2 decimal places).
    Rub,
    /// Belarusian ruble (2 decimal places).
    Byn,
}

impl From<CurrencyDto> for CurrencyCode {
    fn from(value: CurrencyDto) -> Self {
        match value {
            CurrencyDto::Uzs => Self::Uzs,
            CurrencyDto::Usd => Self::Usd,
            CurrencyDto::Eur => Self::Eur,
            CurrencyDto::Rub => Self::Rub,
            CurrencyDto::Byn => Self::Byn,
        }
    }
}

impl From<CurrencyCode> for CurrencyDto {
    fn from(value: CurrencyCode) -> Self {
        match value {
            CurrencyCode::Uzs => Self::Uzs,
            CurrencyCode::Usd => Self::Usd,
            CurrencyCode::Eur => Self::Eur,
            CurrencyCode::Rub => Self::Rub,
            CurrencyCode::Byn => Self::Byn,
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

/// FFI-friendly direction of a savings ledger transaction.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransactionKindDto {
    /// Adds funds to the goal balance.
    Deposit,
    /// Removes funds from the goal balance.
    Withdrawal,
}

impl From<TransactionKindDto> for TransactionKind {
    fn from(value: TransactionKindDto) -> Self {
        match value {
            TransactionKindDto::Deposit => Self::Deposit,
            TransactionKindDto::Withdrawal => Self::Withdrawal,
        }
    }
}

impl From<TransactionKind> for TransactionKindDto {
    fn from(value: TransactionKind) -> Self {
        match value {
            TransactionKind::Deposit => Self::Deposit,
            TransactionKind::Withdrawal => Self::Withdrawal,
        }
    }
}

/// FFI-friendly immutable ledger entry for replaying a goal's transaction history.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LedgerEntryDto {
    /// Unique transaction identifier.
    pub id: String,
    /// Owning goal identifier.
    pub goal_id: String,
    /// Transaction direction (`Deposit` or `Withdrawal`).
    pub kind: TransactionKindDto,
    /// Positive amount in integer minor units.
    pub amount_minor: i64,
    /// Currency of `amount_minor`.
    pub currency: CurrencyDto,
    /// Optional ID of the original transaction reversed by this entry.
    pub reversed_transaction_id: Option<String>,
}

impl From<LedgerEntryDto> for LedgerEntry {
    fn from(value: LedgerEntryDto) -> Self {
        Self {
            id: value.id,
            goal_id: value.goal_id,
            kind: value.kind.into(),
            amount_minor: value.amount_minor,
            currency: value.currency.into(),
            reversed_transaction_id: value.reversed_transaction_id,
        }
    }
}

/// FFI-friendly result of validating a candidate deposit or withdrawal.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ValidatedTransactionDto {
    /// Validated transaction direction.
    pub kind: TransactionKindDto,
    /// Parsed positive amount in integer minor units.
    pub amount_minor: i64,
    /// Transaction currency.
    pub currency: CurrencyDto,
    /// Normalized optional note.
    pub normalized_note: Option<String>,
    /// Resulting saved minor units after applying this transaction.
    pub resulting_saved_minor: i64,
    /// Resulting goal progress snapshot.
    pub resulting_progress: GoalProgressDto,
}

impl From<ValidatedTransaction> for ValidatedTransactionDto {
    fn from(value: ValidatedTransaction) -> Self {
        Self {
            kind: value.kind.into(),
            amount_minor: value.amount_minor,
            currency: value.currency.into(),
            normalized_note: value.normalized_note,
            resulting_saved_minor: value.resulting_saved_minor,
            resulting_progress: GoalProgressDto::from(value.resulting_progress),
        }
    }
}

/// FFI-friendly compensating reversal plan for an existing ledger entry.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReversalPlanDto {
    /// Direction of the compensating entry (opposite of the original entry).
    pub reversal_kind: TransactionKindDto,
    /// Exact minor-unit amount of the original entry.
    pub amount_minor: i64,
    /// Goal currency.
    pub currency: CurrencyDto,
    /// ID of the original entry being reversed.
    pub target_transaction_id: String,
    /// Resulting saved minor units after appending the reversal entry.
    pub resulting_saved_minor: i64,
    /// Resulting goal progress snapshot after appending the reversal entry.
    pub resulting_progress: GoalProgressDto,
}

impl From<ReversalPlan> for ReversalPlanDto {
    fn from(value: ReversalPlan) -> Self {
        Self {
            reversal_kind: value.reversal_kind.into(),
            amount_minor: value.amount_minor,
            currency: value.currency.into(),
            target_transaction_id: value.target_transaction_id,
            resulting_saved_minor: value.resulting_saved_minor,
            resulting_progress: GoalProgressDto::from(value.resulting_progress),
        }
    }
}

/// Validates a candidate deposit or withdrawal and computes the resulting balance
/// and goal progress snapshot.
///
/// # Errors
/// Returns a localized Russian error message on invalid inputs, currency mismatch,
/// insufficient balance, or overflow.
#[flutter_rust_bridge::frb(sync)]
pub fn validate_transaction_api(
    raw_amount: String,
    kind: TransactionKindDto,
    goal_currency: CurrencyDto,
    requested_currency: CurrencyDto,
    current_saved_minor: i64,
    target_minor: i64,
    raw_note: Option<String>,
) -> Result<ValidatedTransactionDto, String> {
    validate_transaction(
        &raw_amount,
        kind.into(),
        goal_currency.into(),
        requested_currency.into(),
        current_saved_minor,
        target_minor,
        raw_note.as_deref(),
    )
    .map(ValidatedTransactionDto::from)
    .map_err(|err| err.to_string())
}

/// Replays a goal's chronological (oldest-first) ledger entries to compute the
/// authoritative [`GoalProgressDto`].
///
/// # Errors
/// Returns a localized Russian error message if any ledger entry is invalid,
/// inconsistent, or drives the balance out of bounds.
#[flutter_rust_bridge::frb(sync)]
pub fn replay_goal_ledger_api(
    goal_id: String,
    target_minor: i64,
    goal_currency: CurrencyDto,
    entries: Vec<LedgerEntryDto>,
) -> Result<GoalProgressDto, String> {
    let ledger: Vec<LedgerEntry> = entries.into_iter().map(LedgerEntry::from).collect();
    replay_goal_ledger(&goal_id, target_minor, goal_currency.into(), &ledger)
        .map(GoalProgressDto::from)
        .map_err(|err| err.to_string())
}

/// Plans a compensating reversal entry for `target_transaction_id` against a goal's
/// chronological ledger history.
///
/// # Errors
/// Returns a localized Russian error message if the target is missing, already
/// reversed, is itself a reversal, or would violate balance constraints.
#[flutter_rust_bridge::frb(sync)]
pub fn plan_transaction_reversal_api(
    goal_id: String,
    target_minor: i64,
    goal_currency: CurrencyDto,
    entries: Vec<LedgerEntryDto>,
    target_transaction_id: String,
) -> Result<ReversalPlanDto, String> {
    let ledger: Vec<LedgerEntry> = entries.into_iter().map(LedgerEntry::from).collect();
    plan_transaction_reversal(
        &goal_id,
        target_minor,
        goal_currency.into(),
        &ledger,
        &target_transaction_id,
    )
    .map(ReversalPlanDto::from)
    .map_err(|err| err.to_string())
}

/// FFI-friendly canonical reduced exchange rate pair.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RatePairDto {
    /// Source currency being converted from.
    pub source_currency: CurrencyDto,
    /// Target currency being converted to.
    pub target_currency: CurrencyDto,
    /// Reduced positive numerator (`> 0`).
    pub rate_numerator: i64,
    /// Reduced positive denominator (`> 0`).
    pub rate_denominator: i64,
    /// Human-readable exchange rate label.
    pub rate_display: String,
}

impl From<RationalRate> for RatePairDto {
    fn from(value: RationalRate) -> Self {
        let rate_display = format_rate_display(&value);
        Self {
            source_currency: value.source.into(),
            target_currency: value.target.into(),
            rate_numerator: value.numerator,
            rate_denominator: value.denominator,
            rate_display,
        }
    }
}

/// FFI-friendly display-only converted goal summary amounts.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConvertedGoalDisplayDto {
    /// Display currency of the converted amounts.
    pub display_currency: CurrencyDto,
    /// Converted saved minor units.
    pub saved_minor: i64,
    /// Converted target minor units.
    pub target_minor: i64,
    /// Converted remaining minor units.
    pub remaining_minor: i64,
    /// Converted overfunded minor units.
    pub overfunded_minor: i64,
    /// Human-readable exchange rate label.
    pub rate_display: String,
}

impl From<ConvertedGoalDisplay> for ConvertedGoalDisplayDto {
    fn from(value: ConvertedGoalDisplay) -> Self {
        Self {
            display_currency: value.display_currency.into(),
            saved_minor: value.saved_minor,
            target_minor: value.target_minor,
            remaining_minor: value.remaining_minor,
            overfunded_minor: value.overfunded_minor,
            rate_display: value.rate_display,
        }
    }
}

/// FFI-friendly validated cross-currency deposit with immutable conversion snapshot.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ValidatedCrossCurrencyDepositDto {
    /// Original deposit amount in `original_currency` minor units.
    pub original_amount_minor: i64,
    /// Currency supplied by the user.
    pub original_currency: CurrencyDto,
    /// Converted deposit amount in `goal_currency` minor units.
    pub converted_amount_minor: i64,
    /// Goal's authoritative accounting currency.
    pub goal_currency: CurrencyDto,
    /// Reduced numerator of the applied rate snapshot.
    pub rate_numerator: i64,
    /// Reduced denominator of the applied rate snapshot.
    pub rate_denominator: i64,
    /// Human-readable display label of the applied rate snapshot.
    pub rate_display: String,
    /// Normalized optional note.
    pub normalized_note: Option<String>,
    /// Resulting saved minor units in `goal_currency`.
    pub resulting_saved_minor: i64,
    /// Resulting goal progress snapshot in `goal_currency`.
    pub resulting_progress: GoalProgressDto,
}

impl From<ValidatedCrossCurrencyDeposit> for ValidatedCrossCurrencyDepositDto {
    fn from(value: ValidatedCrossCurrencyDeposit) -> Self {
        Self {
            original_amount_minor: value.original_amount_minor,
            original_currency: value.original_currency.into(),
            converted_amount_minor: value.converted_amount_minor,
            goal_currency: value.goal_currency.into(),
            rate_numerator: value.rate_numerator,
            rate_denominator: value.rate_denominator,
            rate_display: value.rate_display,
            normalized_note: value.normalized_note,
            resulting_saved_minor: value.resulting_saved_minor,
            resulting_progress: GoalProgressDto::from(value.resulting_progress),
        }
    }
}

/// Validated cross-currency deposit or withdrawal with its immutable conversion snapshot.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ValidatedCrossCurrencyTransactionDto {
    /// Direction of the balance change.
    pub kind: TransactionKindDto,
    /// Original amount in `original_currency` minor units.
    pub original_amount_minor: i64,
    /// Currency supplied by the user.
    pub original_currency: CurrencyDto,
    /// Converted accounting amount in `goal_currency` minor units.
    pub converted_amount_minor: i64,
    /// Goal's authoritative accounting currency.
    pub goal_currency: CurrencyDto,
    /// Reduced numerator of the applied rate snapshot.
    pub rate_numerator: i64,
    /// Reduced denominator of the applied rate snapshot.
    pub rate_denominator: i64,
    /// Human-readable display label of the applied rate snapshot.
    pub rate_display: String,
    /// Normalized optional note.
    pub normalized_note: Option<String>,
    /// Resulting saved minor units in `goal_currency`.
    pub resulting_saved_minor: i64,
    /// Resulting goal progress snapshot in `goal_currency`.
    pub resulting_progress: GoalProgressDto,
}

impl From<ValidatedCrossCurrencyTransaction> for ValidatedCrossCurrencyTransactionDto {
    fn from(value: ValidatedCrossCurrencyTransaction) -> Self {
        Self {
            kind: value.kind.into(),
            original_amount_minor: value.original_amount_minor,
            original_currency: value.original_currency.into(),
            converted_amount_minor: value.converted_amount_minor,
            goal_currency: value.goal_currency.into(),
            rate_numerator: value.rate_numerator,
            rate_denominator: value.rate_denominator,
            rate_display: value.rate_display,
            normalized_note: value.normalized_note,
            resulting_saved_minor: value.resulting_saved_minor,
            resulting_progress: GoalProgressDto::from(value.resulting_progress),
        }
    }
}

/// Builds all 6 canonical cross-currency rate pairs (`USD->UZS`, `UZS->USD`,
/// `EUR->UZS`, `UZS->EUR`, `EUR->USD`, `USD->EUR`) from official CBU decimal rate strings.
///
/// # Errors
/// Returns a localized Russian error message if either CBU rate string is invalid,
/// non-positive, or overflows `i64`.
#[flutter_rust_bridge::frb(sync)]
pub fn build_cbu_rate_pairs_api(
    usd_to_uzs: String,
    eur_to_uzs: String,
) -> Result<Vec<RatePairDto>, String> {
    const CROSS_PAIRS: [(CurrencyCode, CurrencyCode); 6] = [
        (CurrencyCode::Usd, CurrencyCode::Uzs),
        (CurrencyCode::Uzs, CurrencyCode::Usd),
        (CurrencyCode::Eur, CurrencyCode::Uzs),
        (CurrencyCode::Uzs, CurrencyCode::Eur),
        (CurrencyCode::Eur, CurrencyCode::Usd),
        (CurrencyCode::Usd, CurrencyCode::Eur),
    ];

    let mut pairs = Vec::with_capacity(CROSS_PAIRS.len());
    for (source, target) in CROSS_PAIRS {
        let rate = build_cbu_rate_pair(&usd_to_uzs, &eur_to_uzs, source, target)
            .map_err(|err| err.to_string())?;
        pairs.push(RatePairDto::from(rate));
    }
    Ok(pairs)
}

/// Builds one pair from the exact decimal prices and nominals of two CBU quotes.
///
/// # Errors
/// Returns a localized error for invalid, nonpositive or unrepresentable rates.
#[flutter_rust_bridge::frb(sync)]
pub fn build_cbu_quoted_rate_pair_api(
    source: CurrencyDto,
    target: CurrencyDto,
    source_rate: String,
    source_nominal: u32,
    target_rate: String,
    target_nominal: u32,
) -> Result<RatePairDto, String> {
    build_cbu_quoted_rate_pair(
        source.into(),
        target.into(),
        &source_rate,
        source_nominal,
        &target_rate,
        target_nominal,
    )
    .map(RatePairDto::from)
    .map_err(|err| err.to_string())
}

/// Converts a non-negative minor-unit amount between currencies using an exact
/// rational rate and Half-Up rounding.
///
/// # Errors
/// Returns a localized Russian error message if the amount is negative, the rate
/// is non-positive/inconsistent, or the conversion overflows.
#[flutter_rust_bridge::frb(sync)]
pub fn convert_minor_amount_api(
    amount_minor: i64,
    source_currency: CurrencyDto,
    target_currency: CurrencyDto,
    rate_numerator: i64,
    rate_denominator: i64,
) -> Result<i64, String> {
    let rate = RationalRate::new(
        source_currency.into(),
        target_currency.into(),
        rate_numerator,
        rate_denominator,
    )
    .map_err(|err| err.to_string())?;
    convert_minor_units(amount_minor, &rate).map_err(|err| err.to_string())
}

/// Converts a goal's four display summary amounts into `display_currency` without
/// altering underlying goal accounting.
///
/// # Errors
/// Returns a localized Russian error message if the rate is invalid or any conversion overflows.
#[allow(clippy::too_many_arguments)]
#[flutter_rust_bridge::frb(sync)]
pub fn convert_goal_display_api(
    saved_minor: i64,
    target_minor: i64,
    remaining_minor: i64,
    overfunded_minor: i64,
    goal_currency: CurrencyDto,
    display_currency: CurrencyDto,
    rate_numerator: i64,
    rate_denominator: i64,
) -> Result<ConvertedGoalDisplayDto, String> {
    convert_goal_display(
        saved_minor,
        target_minor,
        remaining_minor,
        overfunded_minor,
        goal_currency.into(),
        display_currency.into(),
        rate_numerator,
        rate_denominator,
    )
    .map(ConvertedGoalDisplayDto::from)
    .map_err(|err| err.to_string())
}

/// Validates a deposit entered in `original_currency` against a goal denominated
/// in `goal_currency`, converting via exact rational arithmetic and returning the
/// immutable conversion snapshot and updated progress.
///
/// # Errors
/// Returns a localized Russian error message if the input amount, note, rate, or
/// resulting balance is invalid, or if the converted amount is less than 1 minor unit.
#[allow(clippy::too_many_arguments)]
#[flutter_rust_bridge::frb(sync)]
pub fn validate_cross_currency_deposit_api(
    raw_amount: String,
    original_currency: CurrencyDto,
    goal_currency: CurrencyDto,
    current_saved_minor: i64,
    target_minor: i64,
    rate_numerator: i64,
    rate_denominator: i64,
    raw_note: Option<String>,
) -> Result<ValidatedCrossCurrencyDepositDto, String> {
    validate_cross_currency_deposit(
        &raw_amount,
        original_currency.into(),
        goal_currency.into(),
        current_saved_minor,
        target_minor,
        rate_numerator,
        rate_denominator,
        raw_note.as_deref(),
    )
    .map(ValidatedCrossCurrencyDepositDto::from)
    .map_err(|err| err.to_string())
}

/// Validates a deposit or withdrawal entered in `original_currency` against a
/// goal denominated in `goal_currency`. The returned converted amount is the
/// exact accounting change to persist.
///
/// # Errors
/// Returns a localized Russian error message if the amount, note or rate is
/// invalid, a positive amount converts to zero, a deposit overflows the balance
/// limit, or a withdrawal exceeds the available balance.
#[allow(clippy::too_many_arguments)]
#[flutter_rust_bridge::frb(sync)]
pub fn validate_cross_currency_transaction_api(
    kind: TransactionKindDto,
    raw_amount: String,
    original_currency: CurrencyDto,
    goal_currency: CurrencyDto,
    current_saved_minor: i64,
    target_minor: i64,
    rate_numerator: i64,
    rate_denominator: i64,
    raw_note: Option<String>,
) -> Result<ValidatedCrossCurrencyTransactionDto, String> {
    validate_cross_currency_transaction(
        kind.into(),
        &raw_amount,
        original_currency.into(),
        goal_currency.into(),
        current_saved_minor,
        target_minor,
        rate_numerator,
        rate_denominator,
        raw_note.as_deref(),
    )
    .map(ValidatedCrossCurrencyTransactionDto::from)
    .map_err(|err| err.to_string())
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
        build_cbu_rate_pairs_api, compute_goal_progress, compute_portfolio_summary,
        convert_goal_display_api, convert_minor_amount_api, currency_metadata,
        demo_featured_goal_progress, engine_version, parse_target_amount_api,
        plan_transaction_reversal_api, replay_goal_ledger_api, validate_and_preview_new_goal,
        validate_cross_currency_deposit_api, validate_goal_name_api, validate_transaction_api,
        CurrencyDto, GoalInputDto, LedgerEntryDto, TransactionKindDto,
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

    #[test]
    fn stage_03_transaction_ledger_and_reversal_apis_round_trip() {
        let deposit = validate_transaction_api(
            "4 250 000".to_string(),
            TransactionKindDto::Deposit,
            CurrencyDto::Uzs,
            CurrencyDto::Uzs,
            0,
            17_000_000,
            Some("  Первый взнос  ".to_string()),
        )
        .expect("valid deposit should succeed");
        assert_eq!(deposit.kind, TransactionKindDto::Deposit);
        assert_eq!(deposit.amount_minor, 4_250_000);
        assert_eq!(deposit.normalized_note, Some("Первый взнос".to_string()));
        assert_eq!(deposit.resulting_saved_minor, 4_250_000);
        assert_eq!(deposit.resulting_progress.raw_progress_bps, 2_500);

        let mismatch_err = validate_transaction_api(
            "100.00".to_string(),
            TransactionKindDto::Deposit,
            CurrencyDto::Uzs,
            CurrencyDto::Usd,
            0,
            17_000_000,
            None,
        )
        .expect_err("currency mismatch must fail");
        assert!(mismatch_err.contains("Этапе 04"));

        let entries = vec![
            LedgerEntryDto {
                id: "tx-1".to_string(),
                goal_id: "goal-pixel".to_string(),
                kind: TransactionKindDto::Deposit,
                amount_minor: 4_250_000,
                currency: CurrencyDto::Uzs,
                reversed_transaction_id: None,
            },
            LedgerEntryDto {
                id: "tx-2".to_string(),
                goal_id: "goal-pixel".to_string(),
                kind: TransactionKindDto::Withdrawal,
                amount_minor: 250_000,
                currency: CurrencyDto::Uzs,
                reversed_transaction_id: None,
            },
        ];

        let replayed = replay_goal_ledger_api(
            "goal-pixel".to_string(),
            17_000_000,
            CurrencyDto::Uzs,
            entries.clone(),
        )
        .expect("ledger replay should succeed");
        assert_eq!(replayed.saved_minor, 4_000_000);
        assert_eq!(replayed.remaining_minor, 13_000_000);

        let reversal = plan_transaction_reversal_api(
            "goal-pixel".to_string(),
            17_000_000,
            CurrencyDto::Uzs,
            entries,
            "tx-2".to_string(),
        )
        .expect("reversing withdrawal should succeed");
        assert_eq!(reversal.reversal_kind, TransactionKindDto::Deposit);
        assert_eq!(reversal.amount_minor, 250_000);
        assert_eq!(reversal.target_transaction_id, "tx-2");
        assert_eq!(reversal.resulting_saved_minor, 4_250_000);
        assert_eq!(reversal.resulting_progress.raw_progress_bps, 2_500);
    }

    #[test]
    fn stage_04_multi_currency_apis_round_trip() {
        let pairs = build_cbu_rate_pairs_api("12017.70".to_string(), "13179.81".to_string())
            .expect("CBU rate pairs should build cleanly");
        assert_eq!(pairs.len(), 6);

        let usd_to_uzs = &pairs[0];
        assert_eq!(usd_to_uzs.source_currency, CurrencyDto::Usd);
        assert_eq!(usd_to_uzs.target_currency, CurrencyDto::Uzs);
        assert_eq!(usd_to_uzs.rate_numerator, 120_177);
        assert_eq!(usd_to_uzs.rate_denominator, 10);
        assert_eq!(usd_to_uzs.rate_display, "1 USD = 12 017.70 UZS");

        let converted = convert_minor_amount_api(
            10_000,
            CurrencyDto::Usd,
            CurrencyDto::Uzs,
            usd_to_uzs.rate_numerator,
            usd_to_uzs.rate_denominator,
        )
        .expect("$100 -> UZS should succeed");
        assert_eq!(converted, 1_201_770);

        let uzs_to_usd = &pairs[1];
        let display = convert_goal_display_api(
            4_250_000,
            17_000_000,
            12_750_000,
            0,
            CurrencyDto::Uzs,
            CurrencyDto::Usd,
            uzs_to_usd.rate_numerator,
            uzs_to_usd.rate_denominator,
        )
        .expect("display conversion should succeed");
        assert_eq!(display.display_currency, CurrencyDto::Usd);
        assert_eq!(display.saved_minor, 35_365);
        assert_eq!(display.target_minor, 141_458);
        assert_eq!(display.remaining_minor, 106_094);
        assert_eq!(display.overfunded_minor, 0);
        assert_eq!(display.rate_display, "1 USD = 12 017.70 UZS");

        let deposit = validate_cross_currency_deposit_api(
            "100.00".to_string(),
            CurrencyDto::Usd,
            CurrencyDto::Uzs,
            4_250_000,
            17_000_000,
            usd_to_uzs.rate_numerator,
            usd_to_uzs.rate_denominator,
            Some("  Пополнение в долларах  ".to_string()),
        )
        .expect("cross-currency deposit should succeed");
        assert_eq!(deposit.original_amount_minor, 10_000);
        assert_eq!(deposit.original_currency, CurrencyDto::Usd);
        assert_eq!(deposit.converted_amount_minor, 1_201_770);
        assert_eq!(deposit.goal_currency, CurrencyDto::Uzs);
        assert_eq!(deposit.resulting_saved_minor, 5_451_770);
        assert_eq!(
            deposit.normalized_note,
            Some("Пополнение в долларах".to_string())
        );

        let bad_rate = build_cbu_rate_pairs_api("0".to_string(), "13179.81".to_string());
        assert!(bad_rate.is_err());
    }
}
