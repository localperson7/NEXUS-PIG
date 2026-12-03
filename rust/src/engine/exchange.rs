//! Exact rational multi-currency exchange engine with zero floating-point math.
//!
//! Every exchange rate is stored as a reduced positive rational fraction
//! `numerator / denominator` representing:
//! `1 major unit of source = (numerator / denominator) major units of target`.
//!
//! All minor-unit conversions use widened `u128` arithmetic and deterministic
//! **Half-Up** rounding: `(num + den / 2) / den`.

use std::error::Error;
use std::fmt;

use crate::engine::currency::CurrencyCode;
use crate::engine::progress::{calculate_goal_progress, GoalProgressSnapshot, SavingsError};
use crate::engine::transactions::{
    validate_note, TransactionError, TransactionKind, MAX_SAVED_MINOR,
};
use crate::engine::validation::{parse_target_amount, ValidationError};

/// Maximum number of fractional decimal digits accepted when parsing a decimal exchange rate.
pub const MAX_RATE_DECIMAL_PLACES: usize = 12;

/// Domain errors returned by multi-currency rate parsing, conversion, and deposit validation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExchangeError {
    /// Rate string was empty, malformed, or exceeded [`MAX_RATE_DECIMAL_PLACES`].
    InvalidRateFormat,
    /// Rate numerator or denominator was zero or negative.
    NonPositiveRate,
    /// Reduced rate fraction did not fit in `i64`.
    RateOverflow,
    /// Converted minor-unit value overflowed `u128` or exceeded [`MAX_SAVED_MINOR`].
    ConversionOverflow,
    /// Positive cross-currency amount converted to `0` minor units in the goal's currency.
    ConvertedAmountTooSmall,
    /// Supplied rate fraction is inconsistent with the currency pair (e.g., non-identity for same currency).
    CurrencyRateMismatch,
    /// Underlying transaction/ledger error.
    Transaction(TransactionError),
    /// Underlying input validation error.
    Validation(ValidationError),
    /// Underlying savings progress calculation error.
    Savings(SavingsError),
}

impl fmt::Display for ExchangeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidRateFormat => f.write_str("Некорректный формат курса валют"),
            Self::NonPositiveRate => f.write_str("Курс валют должен быть больше нуля"),
            Self::RateOverflow => f.write_str("Курс валют превышает допустимый диапазон"),
            Self::ConversionOverflow => {
                f.write_str("Результат конвертации превышает допустимый лимит")
            }
            Self::ConvertedAmountTooSmall => {
                f.write_str("После конвертации сумма меньше минимальной единицы валюты цели")
            }
            Self::CurrencyRateMismatch => f.write_str("Курс не соответствует выбранной паре валют"),
            Self::Transaction(err) => err.fmt(f),
            Self::Validation(err) => err.fmt(f),
            Self::Savings(err) => err.fmt(f),
        }
    }
}

impl Error for ExchangeError {}

impl From<TransactionError> for ExchangeError {
    fn from(value: TransactionError) -> Self {
        Self::Transaction(value)
    }
}

impl From<ValidationError> for ExchangeError {
    fn from(value: ValidationError) -> Self {
        Self::Validation(value)
    }
}

impl From<SavingsError> for ExchangeError {
    fn from(value: SavingsError) -> Self {
        Self::Savings(value)
    }
}

/// Computes the greatest common divisor of two `u128` integers using Euclid's algorithm.
const fn gcd_u128(mut a: u128, mut b: u128) -> u128 {
    while b != 0 {
        let rem = a % b;
        a = b;
        b = rem;
    }
    a
}

/// Exact reduced positive rational exchange rate between `source` and `target`.
///
/// Represents `1 major unit of source = (numerator / denominator) major units of target`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct RationalRate {
    /// Source currency being converted from.
    pub source: CurrencyCode,
    /// Target currency being converted to.
    pub target: CurrencyCode,
    /// Reduced positive numerator (`> 0`).
    pub numerator: i64,
    /// Reduced positive denominator (`> 0`).
    pub denominator: i64,
}

impl RationalRate {
    /// Constructs a canonical reduced [`RationalRate`] using Euclidean GCD.
    ///
    /// # Errors
    /// - [`ExchangeError::NonPositiveRate`] if `numerator <= 0` or `denominator <= 0`.
    /// - [`ExchangeError::CurrencyRateMismatch`] if `source == target` and `numerator != denominator`.
    /// - [`ExchangeError::RateOverflow`] if the reduced values cannot be represented in `i64`.
    pub fn new(
        source: CurrencyCode,
        target: CurrencyCode,
        numerator: i64,
        denominator: i64,
    ) -> Result<Self, ExchangeError> {
        if numerator <= 0 || denominator <= 0 {
            return Err(ExchangeError::NonPositiveRate);
        }
        let num_u128 = u128::try_from(numerator).map_err(|_| ExchangeError::NonPositiveRate)?;
        let den_u128 = u128::try_from(denominator).map_err(|_| ExchangeError::NonPositiveRate)?;
        Self::from_u128(source, target, num_u128, den_u128)
    }

    /// Constructs a canonical reduced [`RationalRate`] from `u128` components.
    fn from_u128(
        source: CurrencyCode,
        target: CurrencyCode,
        numerator: u128,
        denominator: u128,
    ) -> Result<Self, ExchangeError> {
        if numerator == 0 || denominator == 0 {
            return Err(ExchangeError::NonPositiveRate);
        }

        let divisor = gcd_u128(numerator, denominator);
        let reduced_num = numerator / divisor;
        let reduced_den = denominator / divisor;

        if source == target && reduced_num != reduced_den {
            return Err(ExchangeError::CurrencyRateMismatch);
        }

        let numerator_i64 = i64::try_from(reduced_num).map_err(|_| ExchangeError::RateOverflow)?;
        let denominator_i64 =
            i64::try_from(reduced_den).map_err(|_| ExchangeError::RateOverflow)?;

        Ok(Self {
            source,
            target,
            numerator: numerator_i64,
            denominator: denominator_i64,
        })
    }

    /// Returns the exact `1 / 1` identity rate for a currency.
    #[must_use]
    pub const fn identity(currency: CurrencyCode) -> Self {
        Self {
            source: currency,
            target: currency,
            numerator: 1,
            denominator: 1,
        }
    }
}

/// Splits an unsigned decimal rate string into `(integer_part, optional_fractional_part)`.
fn split_unsigned_rate(input: &str) -> Result<(&str, Option<&str>), ExchangeError> {
    if input.is_empty() {
        return Err(ExchangeError::InvalidRateFormat);
    }

    let mut separator_index: Option<usize> = None;
    for (idx, byte) in input.bytes().enumerate() {
        match byte {
            b'0'..=b'9' => {}
            b'.' | b',' => {
                if separator_index.is_some() {
                    return Err(ExchangeError::InvalidRateFormat);
                }
                separator_index = Some(idx);
            }
            _ => return Err(ExchangeError::InvalidRateFormat),
        }
    }

    if let Some(sep_idx) = separator_index {
        let int_part = &input[..sep_idx];
        let frac_part = &input[sep_idx + 1..];
        if frac_part.is_empty() {
            return Err(ExchangeError::InvalidRateFormat);
        }
        Ok((int_part, Some(frac_part)))
    } else {
        Ok((input, None))
    }
}

/// Parses a positive decimal exchange rate string into a reduced [`RationalRate`]
/// without using any floating-point arithmetic.
///
/// Accepts up to [`MAX_RATE_DECIMAL_PLACES`] (12) fractional digits.
///
/// # Errors
/// - [`ExchangeError::InvalidRateFormat`] for empty, malformed, or >12-decimal inputs.
/// - [`ExchangeError::NonPositiveRate`] for negative or zero rates.
/// - [`ExchangeError::RateOverflow`] if the reduced fraction exceeds `i64::MAX`.
/// - [`ExchangeError::CurrencyRateMismatch`] if `source == target` and the parsed rate is not `1`.
pub fn parse_decimal_rate_to_rational(
    raw_rate: &str,
    source: CurrencyCode,
    target: CurrencyCode,
) -> Result<RationalRate, ExchangeError> {
    let trimmed = raw_rate.trim();
    if trimmed.is_empty() {
        return Err(ExchangeError::InvalidRateFormat);
    }

    if let Some(rest) = trimmed.strip_prefix('-') {
        let _ = split_unsigned_rate(rest)?;
        return Err(ExchangeError::NonPositiveRate);
    }

    let (int_part, frac_part) = split_unsigned_rate(trimmed)?;

    let frac_len = frac_part.map_or(0, str::len);
    if frac_len > MAX_RATE_DECIMAL_PLACES {
        return Err(ExchangeError::InvalidRateFormat);
    }

    let mut num: u128 = 0;
    for byte in int_part.bytes() {
        let digit = u128::from(byte - b'0');
        num = num
            .checked_mul(10)
            .and_then(|v| v.checked_add(digit))
            .ok_or(ExchangeError::RateOverflow)?;
    }

    if let Some(frac) = frac_part {
        for byte in frac.bytes() {
            let digit = u128::from(byte - b'0');
            num = num
                .checked_mul(10)
                .and_then(|v| v.checked_add(digit))
                .ok_or(ExchangeError::RateOverflow)?;
        }
    }

    if num == 0 {
        return Err(ExchangeError::NonPositiveRate);
    }

    let frac_pow = u32::try_from(frac_len).map_err(|_| ExchangeError::InvalidRateFormat)?;
    let den = 10_u128.pow(frac_pow);

    RationalRate::from_u128(source, target, num, den)
}

/// Builds an exact reduced [`RationalRate`] for any of the 9 currency pairs
/// (`3` identity + `6` cross pairs) from official CBU `USD -> UZS` and `EUR -> UZS`
/// decimal rate strings.
///
/// # Errors
/// Returns [`ExchangeError`] if either rate string is invalid, non-positive, or
/// if the derived cross-rate overflows `i64`.
pub fn build_cbu_rate_pair(
    usd_to_uzs_str: &str,
    eur_to_uzs_str: &str,
    source: CurrencyCode,
    target: CurrencyCode,
) -> Result<RationalRate, ExchangeError> {
    let quote = |currency| match currency {
        CurrencyCode::Uzs => Ok("1"),
        CurrencyCode::Usd => Ok(usd_to_uzs_str),
        CurrencyCode::Eur => Ok(eur_to_uzs_str),
        _ => Err(ExchangeError::CurrencyRateMismatch),
    };
    // Preserve validation of both legacy quotes even for an identity pair.
    parse_decimal_rate_to_rational(usd_to_uzs_str, CurrencyCode::Usd, CurrencyCode::Uzs)?;
    parse_decimal_rate_to_rational(eur_to_uzs_str, CurrencyCode::Eur, CurrencyCode::Uzs)?;
    build_cbu_quoted_rate_pair(source, target, quote(source)?, 1, quote(target)?, 1)
}

/// Divides each CBU quote by its nominal before composing an exact cross-rate.
/// For the base currency UZS the quote is 1 UZS for 1 UZS.
///
/// # Errors
/// Returns [ExchangeError] for invalid quotes, a zero nominal or overflow.
pub fn build_cbu_quoted_rate_pair(
    source: CurrencyCode,
    target: CurrencyCode,
    source_rate: &str,
    source_nominal: u32,
    target_rate: &str,
    target_nominal: u32,
) -> Result<RationalRate, ExchangeError> {
    let unit_quote = |currency, raw, nominal| {
        let quote = parse_decimal_rate_to_rational(raw, currency, CurrencyCode::Uzs)?;
        RationalRate::from_u128(
            currency,
            CurrencyCode::Uzs,
            quote.numerator as u128,
            (quote.denominator as u128) * u128::from(nominal),
        )
    };
    let from = unit_quote(source, source_rate, source_nominal)?;
    let to = unit_quote(target, target_rate, target_nominal)?;
    RationalRate::from_u128(
        source,
        target,
        (from.numerator as u128) * (to.denominator as u128),
        (from.denominator as u128) * (to.numerator as u128),
    )
}

/// Formats an unsigned integer with ASCII space thousands grouping (e.g., `12017` -> `"12 017"`).
fn format_grouped_u128(value: u128) -> String {
    let digits = value.to_string();
    let len = digits.len();
    let mut out = String::with_capacity(len + len / 3);
    for (idx, ch) in digits.chars().enumerate() {
        if idx > 0 && (len - idx).is_multiple_of(3) {
            out.push(' ');
        }
        out.push(ch);
    }
    out
}

/// Formats a positive rational `num / den` to `decimals` fixed fractional places
/// using exact `u128` Half-Up rounding and space thousands grouping.
fn format_rational_fixed(num: u128, den: u128, decimals: u32) -> String {
    let scale = 10_u128.pow(decimals);
    let scaled = num.saturating_mul(scale);
    let rounded = scaled.saturating_add(den / 2) / den;
    let whole = rounded / scale;
    let frac = rounded % scale;

    let whole_str = format_grouped_u128(whole);
    if decimals == 0 {
        whole_str
    } else {
        format!("{whole_str}.{frac:0width$}", width = decimals as usize)
    }
}

/// Formats a [`RationalRate`] into a clear, human-readable string using pure integer math.
///
/// - `USD -> UZS` / `EUR -> UZS`: `"1 USD = 12 017.70 UZS"` (2 decimals, grouped)
/// - `UZS -> USD` / `UZS -> EUR`: displays the intuitive inverse `"1 USD = 12 017.70 UZS"`
///   while preserving the exact rational fraction for `UZS -> USD` conversion.
/// - `EUR -> USD` / `USD -> EUR`: `"1 EUR = 1.0967 USD"` (4 decimals)
/// - Identity pairs: `"1 UZS = 1 UZS"`
#[must_use]
pub fn format_rate_display(rate: &RationalRate) -> String {
    if rate.source == rate.target {
        return format!("1 {} = 1 {}", rate.source.code(), rate.target.code());
    }

    let num = u128::try_from(rate.numerator).unwrap_or(1);
    let den = u128::try_from(rate.denominator).unwrap_or(1);

    if rate.target == CurrencyCode::Uzs {
        let formatted = format_rational_fixed(num, den, 2);
        format!("1 {} = {formatted} UZS", rate.source.code())
    } else if rate.source == CurrencyCode::Uzs {
        let formatted = format_rational_fixed(den, num, 2);
        format!("1 {} = {formatted} UZS", rate.target.code())
    } else {
        let formatted = format_rational_fixed(num, den, 4);
        format!(
            "1 {} = {formatted} {}",
            rate.source.code(),
            rate.target.code()
        )
    }
}

/// Converts a non-negative minor-unit amount from `rate.source` to `rate.target`
/// using exact `u128` arithmetic and deterministic Half-Up rounding.
///
/// # Errors
/// - [`ExchangeError::Validation`] (`NegativeAmount`) if `amount_minor < 0`.
/// - [`ExchangeError::NonPositiveRate`] if `rate.numerator <= 0` or `rate.denominator <= 0`.
/// - [`ExchangeError::CurrencyRateMismatch`] if `rate.source == rate.target` and `numerator != denominator`.
/// - [`ExchangeError::ConversionOverflow`] if the intermediate or converted value overflows.
pub fn convert_minor_units(amount_minor: i64, rate: &RationalRate) -> Result<i64, ExchangeError> {
    if amount_minor < 0 {
        return Err(ExchangeError::Validation(ValidationError::NegativeAmount));
    }
    if rate.numerator <= 0 || rate.denominator <= 0 {
        return Err(ExchangeError::NonPositiveRate);
    }
    if rate.source == rate.target {
        if rate.numerator != rate.denominator {
            return Err(ExchangeError::CurrencyRateMismatch);
        }
        return Ok(amount_minor);
    }
    if amount_minor == 0 {
        return Ok(0);
    }

    let amount_u128 =
        u128::try_from(amount_minor).map_err(|_| ExchangeError::ConversionOverflow)?;
    let num_rate = u128::try_from(rate.numerator).map_err(|_| ExchangeError::NonPositiveRate)?;
    let den_rate = u128::try_from(rate.denominator).map_err(|_| ExchangeError::NonPositiveRate)?;

    let pow_s = 10_u128.pow(u32::from(rate.source.decimal_places()));
    let pow_t = 10_u128.pow(u32::from(rate.target.decimal_places()));

    let num = amount_u128
        .checked_mul(num_rate)
        .and_then(|v| v.checked_mul(pow_t))
        .ok_or(ExchangeError::ConversionOverflow)?;
    let den = den_rate
        .checked_mul(pow_s)
        .ok_or(ExchangeError::ConversionOverflow)?;

    let rounded = num
        .checked_add(den / 2)
        .ok_or(ExchangeError::ConversionOverflow)?
        / den;

    let max_allowed =
        u128::try_from(MAX_SAVED_MINOR).map_err(|_| ExchangeError::ConversionOverflow)?;
    if rounded > max_allowed {
        return Err(ExchangeError::ConversionOverflow);
    }

    i64::try_from(rounded).map_err(|_| ExchangeError::ConversionOverflow)
}

/// Display-only converted snapshot of a goal's four monetary summary fields.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConvertedGoalDisplay {
    /// Currency in which the display amounts are expressed.
    pub display_currency: CurrencyCode,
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

/// Converts a goal's display amounts into `display_currency` without altering
/// goal accounting or progress percentages.
///
/// # Errors
/// Returns [`ExchangeError`] if the rate is invalid or any converted amount overflows.
#[allow(clippy::too_many_arguments)]
pub fn convert_goal_display(
    saved_minor: i64,
    target_minor: i64,
    remaining_minor: i64,
    overfunded_minor: i64,
    goal_currency: CurrencyCode,
    display_currency: CurrencyCode,
    rate_numerator: i64,
    rate_denominator: i64,
) -> Result<ConvertedGoalDisplay, ExchangeError> {
    let rate = RationalRate::new(
        goal_currency,
        display_currency,
        rate_numerator,
        rate_denominator,
    )?;

    Ok(ConvertedGoalDisplay {
        display_currency,
        saved_minor: convert_minor_units(saved_minor, &rate)?,
        target_minor: convert_minor_units(target_minor, &rate)?,
        remaining_minor: convert_minor_units(remaining_minor, &rate)?,
        overfunded_minor: convert_minor_units(overfunded_minor, &rate)?,
        rate_display: format_rate_display(&rate),
    })
}

/// Validated cross-currency deposit ready to be persisted with an immutable conversion snapshot.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ValidatedCrossCurrencyDeposit {
    /// Original deposit amount in `original_currency` minor units.
    pub original_amount_minor: i64,
    /// Currency supplied by the user.
    pub original_currency: CurrencyCode,
    /// Converted deposit amount in `goal_currency` minor units.
    pub converted_amount_minor: i64,
    /// Goal's authoritative accounting currency.
    pub goal_currency: CurrencyCode,
    /// Reduced numerator of the applied rate snapshot.
    pub rate_numerator: i64,
    /// Reduced denominator of the applied rate snapshot.
    pub rate_denominator: i64,
    /// Human-readable display label of the applied rate snapshot.
    pub rate_display: String,
    /// Normalized optional note.
    pub normalized_note: Option<String>,
    /// Authoritative goal saved balance after applying the converted deposit.
    pub resulting_saved_minor: i64,
    /// Authoritative goal progress snapshot after applying the converted deposit.
    pub resulting_progress: GoalProgressSnapshot,
}

/// Validated cross-currency deposit or withdrawal ready to be persisted with an
/// immutable conversion snapshot.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ValidatedCrossCurrencyTransaction {
    /// Direction of the balance change.
    pub kind: TransactionKind,
    /// Original amount in `original_currency` minor units, as entered by the user.
    pub original_amount_minor: i64,
    /// Currency supplied by the user.
    pub original_currency: CurrencyCode,
    /// Converted accounting amount in `goal_currency` minor units (always positive).
    pub converted_amount_minor: i64,
    /// Goal's authoritative accounting currency.
    pub goal_currency: CurrencyCode,
    /// Reduced numerator of the applied rate snapshot.
    pub rate_numerator: i64,
    /// Reduced denominator of the applied rate snapshot.
    pub rate_denominator: i64,
    /// Human-readable display label of the applied rate snapshot.
    pub rate_display: String,
    /// Normalized optional note.
    pub normalized_note: Option<String>,
    /// Authoritative goal saved balance after applying the converted amount.
    pub resulting_saved_minor: i64,
    /// Authoritative goal progress snapshot after applying the converted amount.
    pub resulting_progress: GoalProgressSnapshot,
}

impl From<ValidatedCrossCurrencyTransaction> for ValidatedCrossCurrencyDeposit {
    fn from(value: ValidatedCrossCurrencyTransaction) -> Self {
        Self {
            original_amount_minor: value.original_amount_minor,
            original_currency: value.original_currency,
            converted_amount_minor: value.converted_amount_minor,
            goal_currency: value.goal_currency,
            rate_numerator: value.rate_numerator,
            rate_denominator: value.rate_denominator,
            rate_display: value.rate_display,
            normalized_note: value.normalized_note,
            resulting_saved_minor: value.resulting_saved_minor,
            resulting_progress: value.resulting_progress,
        }
    }
}

/// Validates a deposit entered in `original_currency` against a goal denominated
/// in `goal_currency`. Equivalent to [`validate_cross_currency_transaction`] with
/// [`TransactionKind::Deposit`].
///
/// # Errors
/// See [`validate_cross_currency_transaction`].
#[allow(clippy::too_many_arguments)]
pub fn validate_cross_currency_deposit(
    raw_amount: &str,
    original_currency: CurrencyCode,
    goal_currency: CurrencyCode,
    current_saved_minor: i64,
    target_minor: i64,
    rate_numerator: i64,
    rate_denominator: i64,
    raw_note: Option<&str>,
) -> Result<ValidatedCrossCurrencyDeposit, ExchangeError> {
    validate_cross_currency_transaction(
        TransactionKind::Deposit,
        raw_amount,
        original_currency,
        goal_currency,
        current_saved_minor,
        target_minor,
        rate_numerator,
        rate_denominator,
        raw_note,
    )
    .map(ValidatedCrossCurrencyDeposit::from)
}

/// Validates a deposit or withdrawal entered in `original_currency` against a
/// goal denominated in `goal_currency`.
///
/// The original amount is converted once with exact rational arithmetic and the
/// established half-up rounding to the goal's minor unit. The converted amount
/// is the only value that changes the accounting balance, so later reversals
/// never depend on a newer exchange rate.
///
/// # Errors
/// - [`ExchangeError::Savings`] if `current_saved_minor < 0` or `target_minor <= 0`.
/// - [`ExchangeError::Validation`] if `raw_amount` is invalid for `original_currency`.
/// - [`ExchangeError::Transaction`] if `raw_note` is invalid, a deposit exceeds
///   [`MAX_SAVED_MINOR`], or a withdrawal exceeds the available balance.
/// - [`ExchangeError::NonPositiveRate`] / [`ExchangeError::CurrencyRateMismatch`] /
///   [`ExchangeError::ConversionOverflow`] for an invalid or overflowing conversion.
/// - [`ExchangeError::ConvertedAmountTooSmall`] if a positive amount converts to
///   `0` minor units in `goal_currency`.
#[allow(clippy::too_many_arguments)]
pub fn validate_cross_currency_transaction(
    kind: TransactionKind,
    raw_amount: &str,
    original_currency: CurrencyCode,
    goal_currency: CurrencyCode,
    current_saved_minor: i64,
    target_minor: i64,
    rate_numerator: i64,
    rate_denominator: i64,
    raw_note: Option<&str>,
) -> Result<ValidatedCrossCurrencyTransaction, ExchangeError> {
    if current_saved_minor < 0 {
        return Err(ExchangeError::Savings(SavingsError::NegativeSavedAmount));
    }
    if target_minor <= 0 {
        return Err(ExchangeError::Savings(
            SavingsError::NonPositiveTargetAmount,
        ));
    }

    let parsed = parse_target_amount(raw_amount, original_currency)?;
    let normalized_note = validate_note(raw_note)?;

    let (rate, converted_amount_minor) = if original_currency == goal_currency {
        (RationalRate::identity(goal_currency), parsed.minor_units)
    } else {
        let rate = RationalRate::new(
            original_currency,
            goal_currency,
            rate_numerator,
            rate_denominator,
        )?;
        let converted = convert_minor_units(parsed.minor_units, &rate)?;
        if converted == 0 {
            return Err(ExchangeError::ConvertedAmountTooSmall);
        }
        (rate, converted)
    };

    let resulting_saved_minor = match kind {
        TransactionKind::Deposit => {
            let next = i128::from(current_saved_minor) + i128::from(converted_amount_minor);
            if next > i128::from(MAX_SAVED_MINOR) {
                return Err(ExchangeError::Transaction(
                    TransactionError::BalanceOverflow,
                ));
            }
            i64::try_from(next)
                .map_err(|_| ExchangeError::Transaction(TransactionError::BalanceOverflow))?
        }
        TransactionKind::Withdrawal => {
            if converted_amount_minor > current_saved_minor {
                return Err(ExchangeError::Transaction(
                    TransactionError::InsufficientBalance {
                        available_minor: current_saved_minor,
                        requested_minor: converted_amount_minor,
                    },
                ));
            }
            current_saved_minor - converted_amount_minor
        }
    };

    let resulting_progress =
        calculate_goal_progress(resulting_saved_minor, target_minor, goal_currency)?;

    Ok(ValidatedCrossCurrencyTransaction {
        kind,
        original_amount_minor: parsed.minor_units,
        original_currency,
        converted_amount_minor,
        goal_currency,
        rate_numerator: rate.numerator,
        rate_denominator: rate.denominator,
        rate_display: format_rate_display(&rate),
        normalized_note,
        resulting_saved_minor,
        resulting_progress,
    })
}

#[cfg(test)]
mod tests {
    use super::{
        build_cbu_quoted_rate_pair, build_cbu_rate_pair, convert_goal_display, convert_minor_units,
        format_rate_display, parse_decimal_rate_to_rational, validate_cross_currency_deposit,
        validate_cross_currency_transaction, ExchangeError, RationalRate,
    };
    use crate::engine::currency::CurrencyCode;
    use crate::engine::progress::MAX_CLAMPED_PROGRESS_BPS;
    use crate::engine::transactions::{
        plan_transaction_reversal, replay_goal_ledger, LedgerEntry, TransactionError,
        TransactionKind, MAX_SAVED_MINOR,
    };

    const CBU_USD_UZS: &str = "12017.70";
    const CBU_EUR_UZS: &str = "13179.81";

    #[test]
    fn cbu_quoted_nominals_compose_without_intermediate_rounding() {
        let rub_to_byn = build_cbu_quoted_rate_pair(
            CurrencyCode::Rub,
            CurrencyCode::Byn,
            "15000.00",
            100,
            "40000.00",
            10,
        )
        .expect("valid RUB and BYN quotes");
        assert_eq!((rub_to_byn.numerator, rub_to_byn.denominator), (3, 80));
        assert_eq!(
            build_cbu_quoted_rate_pair(CurrencyCode::Rub, CurrencyCode::Uzs, "15000", 0, "1", 1),
            Err(ExchangeError::NonPositiveRate)
        );
    }

    #[test]
    fn parses_fractional_rates_and_reduces_via_gcd() {
        let usd_uzs =
            parse_decimal_rate_to_rational(CBU_USD_UZS, CurrencyCode::Usd, CurrencyCode::Uzs)
                .expect("valid USD->UZS rate");
        assert_eq!(usd_uzs.numerator, 120_177);
        assert_eq!(usd_uzs.denominator, 10);
        assert_eq!(format_rate_display(&usd_uzs), "1 USD = 12 017.70 UZS");

        let eur_uzs =
            parse_decimal_rate_to_rational(CBU_EUR_UZS, CurrencyCode::Eur, CurrencyCode::Uzs)
                .expect("valid EUR->UZS rate");
        assert_eq!(eur_uzs.numerator, 1_317_981);
        assert_eq!(eur_uzs.denominator, 100);
        assert_eq!(format_rate_display(&eur_uzs), "1 EUR = 13 179.81 UZS");

        let usd_eur =
            parse_decimal_rate_to_rational("0.914315", CurrencyCode::Usd, CurrencyCode::Eur)
                .expect("valid 6-decimal rate");
        assert_eq!(usd_eur.numerator, 182_863);
        assert_eq!(usd_eur.denominator, 200_000);
        assert_eq!(format_rate_display(&usd_eur), "1 USD = 0.9143 EUR");
    }

    #[test]
    fn all_six_cross_directions_and_identities_work() {
        // 1. USD -> UZS: $100.00 (10_000 cents) * 12017.70 = 1_201_770 UZS
        let r_usd_uzs = build_cbu_rate_pair(
            CBU_USD_UZS,
            CBU_EUR_UZS,
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
        )
        .expect("USD->UZS");
        assert_eq!(convert_minor_units(10_000, &r_usd_uzs), Ok(1_201_770));

        // 2. UZS -> USD: 1_201_770 UZS -> $100.00 (10_000 cents)
        let r_uzs_usd = build_cbu_rate_pair(
            CBU_USD_UZS,
            CBU_EUR_UZS,
            CurrencyCode::Uzs,
            CurrencyCode::Usd,
        )
        .expect("UZS->USD");
        assert_eq!(convert_minor_units(1_201_770, &r_uzs_usd), Ok(10_000));
        assert_eq!(format_rate_display(&r_uzs_usd), "1 USD = 12 017.70 UZS");

        // 3. EUR -> UZS: €100.00 (10_000 cents) * 13179.81 = 1_317_981 UZS
        let r_eur_uzs = build_cbu_rate_pair(
            CBU_USD_UZS,
            CBU_EUR_UZS,
            CurrencyCode::Eur,
            CurrencyCode::Uzs,
        )
        .expect("EUR->UZS");
        assert_eq!(convert_minor_units(10_000, &r_eur_uzs), Ok(1_317_981));

        // 4. UZS -> EUR: 1_317_981 UZS -> €100.00 (10_000 cents)
        let r_uzs_eur = build_cbu_rate_pair(
            CBU_USD_UZS,
            CBU_EUR_UZS,
            CurrencyCode::Uzs,
            CurrencyCode::Eur,
        )
        .expect("UZS->EUR");
        assert_eq!(convert_minor_units(1_317_981, &r_uzs_eur), Ok(10_000));
        assert_eq!(format_rate_display(&r_uzs_eur), "1 EUR = 13 179.81 UZS");

        // 5. EUR -> USD: €100.00 * (13179.81 / 12017.70) = 109.6699867... -> $109.67 (10_967 cents)
        let r_eur_usd = build_cbu_rate_pair(
            CBU_USD_UZS,
            CBU_EUR_UZS,
            CurrencyCode::Eur,
            CurrencyCode::Usd,
        )
        .expect("EUR->USD");
        assert_eq!(convert_minor_units(10_000, &r_eur_usd), Ok(10_967));
        assert_eq!(format_rate_display(&r_eur_usd), "1 EUR = 1.0967 USD");

        // 6. USD -> EUR: $100.00 * (12017.70 / 13179.81) = 91.1826498... -> €91.18 (9_118 cents)
        let r_usd_eur = build_cbu_rate_pair(
            CBU_USD_UZS,
            CBU_EUR_UZS,
            CurrencyCode::Usd,
            CurrencyCode::Eur,
        )
        .expect("USD->EUR");
        assert_eq!(convert_minor_units(10_000, &r_usd_eur), Ok(9_118));
        assert_eq!(format_rate_display(&r_usd_eur), "1 USD = 0.9118 EUR");

        // Identities
        let r_id = build_cbu_rate_pair(
            CBU_USD_UZS,
            CBU_EUR_UZS,
            CurrencyCode::Uzs,
            CurrencyCode::Uzs,
        )
        .expect("identity");
        assert_eq!(r_id, RationalRate::identity(CurrencyCode::Uzs));
        assert_eq!(convert_minor_units(4_250_000, &r_id), Ok(4_250_000));
        assert_eq!(format_rate_display(&r_id), "1 UZS = 1 UZS");
    }

    #[test]
    fn exact_half_up_rounding_boundaries() {
        // Rate: 1 USD = 1.5000 EUR (3 / 2)
        // 1 cent USD -> 1.5 cents EUR -> rounds half-up to 2 cents EUR.
        let half_rate =
            RationalRate::new(CurrencyCode::Usd, CurrencyCode::Eur, 3, 2).expect("valid");
        assert_eq!(convert_minor_units(1, &half_rate), Ok(2));

        // Rate: 1 USD = 1.4999 EUR (14_999 / 10_000)
        // 1 cent USD -> 1.4999 cents EUR -> rounds down to 1 cent EUR.
        let below_half =
            RationalRate::new(CurrencyCode::Usd, CurrencyCode::Eur, 14_999, 10_000).expect("valid");
        assert_eq!(convert_minor_units(1, &below_half), Ok(1));

        // Rate: 1 USD = 1.5000 EUR -> 2 cents USD = exact 3 cents EUR.
        assert_eq!(convert_minor_units(2, &half_rate), Ok(3));
    }

    #[test]
    fn very_small_amounts_display_zero_but_deposit_rejects_too_small() {
        let uzs_to_usd = build_cbu_rate_pair(
            CBU_USD_UZS,
            CBU_EUR_UZS,
            CurrencyCode::Uzs,
            CurrencyCode::Usd,
        )
        .expect("UZS->USD");

        // 10 UZS at 12_017.70 UZS/USD = 0.0832 cents -> Half-Up rounds to 0 cents for display.
        assert_eq!(convert_minor_units(10, &uzs_to_usd), Ok(0));

        let display = convert_goal_display(
            10,
            1_000_000,
            999_990,
            0,
            CurrencyCode::Uzs,
            CurrencyCode::Usd,
            uzs_to_usd.numerator,
            uzs_to_usd.denominator,
        )
        .expect("display conversion should succeed even when small amount rounds to 0");
        assert_eq!(display.saved_minor, 0);

        // Cross-currency deposit of 10 UZS into a USD goal must fail with ConvertedAmountTooSmall.
        let err = validate_cross_currency_deposit(
            "10",
            CurrencyCode::Uzs,
            CurrencyCode::Usd,
            0,
            100_000,
            uzs_to_usd.numerator,
            uzs_to_usd.denominator,
            None,
        )
        .expect_err("deposit converting to 0 minor units must fail");
        assert_eq!(err, ExchangeError::ConvertedAmountTooSmall);
        assert_eq!(
            err.to_string(),
            "После конвертации сумма меньше минимальной единицы валюты цели"
        );
    }

    #[test]
    fn large_amounts_and_conversion_overflow_protection() {
        let usd_to_uzs = build_cbu_rate_pair(
            CBU_USD_UZS,
            CBU_EUR_UZS,
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
        )
        .expect("USD->UZS");

        // $10_000_000.00 (1_000_000_000 cents) -> 120_177_000_000 UZS (well within MAX_SAVED_MINOR)
        assert_eq!(
            convert_minor_units(1_000_000_000, &usd_to_uzs),
            Ok(120_177_000_000)
        );

        // Converting MAX_SAVED_MINOR cents USD to UZS exceeds MAX_SAVED_MINOR -> ConversionOverflow
        assert_eq!(
            convert_minor_units(MAX_SAVED_MINOR, &usd_to_uzs),
            Err(ExchangeError::ConversionOverflow)
        );
    }

    #[test]
    fn invalid_zero_and_negative_rates_are_rejected() {
        assert_eq!(
            RationalRate::new(CurrencyCode::Usd, CurrencyCode::Uzs, 0, 1),
            Err(ExchangeError::NonPositiveRate)
        );
        assert_eq!(
            RationalRate::new(CurrencyCode::Usd, CurrencyCode::Uzs, -12_000, 1),
            Err(ExchangeError::NonPositiveRate)
        );
        assert_eq!(
            RationalRate::new(CurrencyCode::Usd, CurrencyCode::Uzs, 12_000, 0),
            Err(ExchangeError::NonPositiveRate)
        );
        assert_eq!(
            RationalRate::new(CurrencyCode::Usd, CurrencyCode::Usd, 2, 1),
            Err(ExchangeError::CurrencyRateMismatch)
        );
        assert_eq!(
            parse_decimal_rate_to_rational("0.00", CurrencyCode::Usd, CurrencyCode::Uzs),
            Err(ExchangeError::NonPositiveRate)
        );
        assert_eq!(
            parse_decimal_rate_to_rational("-12017.70", CurrencyCode::Usd, CurrencyCode::Uzs),
            Err(ExchangeError::NonPositiveRate)
        );
        assert_eq!(
            parse_decimal_rate_to_rational("abc", CurrencyCode::Usd, CurrencyCode::Uzs),
            Err(ExchangeError::InvalidRateFormat)
        );
        assert_eq!(
            parse_decimal_rate_to_rational("12.34.56", CurrencyCode::Usd, CurrencyCode::Uzs),
            Err(ExchangeError::InvalidRateFormat)
        );
        assert_eq!(
            parse_decimal_rate_to_rational("0.1234567890123", CurrencyCode::Usd, CurrencyCode::Uzs),
            Err(ExchangeError::InvalidRateFormat)
        );
    }

    #[test]
    fn cross_currency_deposit_reaches_completion_and_overfunded() {
        // Goal: 12_017_700 UZS ($1_000 at 12_017.70 UZS/USD).
        let usd_to_uzs = build_cbu_rate_pair(
            CBU_USD_UZS,
            CBU_EUR_UZS,
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
        )
        .expect("USD->UZS");

        // Deposit $1_000.00 -> exact 100% completion.
        let completed = validate_cross_currency_deposit(
            "1 000",
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
            0,
            12_017_700,
            usd_to_uzs.numerator,
            usd_to_uzs.denominator,
            Some("  Долларовый взнос  "),
        )
        .expect("exact 100% cross-currency deposit should succeed");
        assert_eq!(completed.original_amount_minor, 100_000);
        assert_eq!(completed.converted_amount_minor, 12_017_700);
        assert_eq!(completed.resulting_saved_minor, 12_017_700);
        assert_eq!(
            completed.normalized_note,
            Some("Долларовый взнос".to_string())
        );
        assert_eq!(completed.resulting_progress.raw_progress_bps, 10_000);
        assert_eq!(
            completed.resulting_progress.clamped_progress_bps,
            MAX_CLAMPED_PROGRESS_BPS
        );
        assert!(completed.resulting_progress.is_completed);
        assert!(!completed.resulting_progress.is_overfunded);

        // Deposit another $100.00 -> overfunded by 1_201_770 UZS.
        let overfunded = validate_cross_currency_deposit(
            "100.00",
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
            completed.resulting_saved_minor,
            12_017_700,
            usd_to_uzs.numerator,
            usd_to_uzs.denominator,
            None,
        )
        .expect("overfunding cross-currency deposit should succeed");
        assert_eq!(overfunded.converted_amount_minor, 1_201_770);
        assert_eq!(overfunded.resulting_saved_minor, 13_219_470);
        assert_eq!(overfunded.resulting_progress.remaining_minor, 0);
        assert_eq!(overfunded.resulting_progress.overfunded_minor, 1_201_770);
        assert_eq!(overfunded.resulting_progress.raw_progress_bps, 11_000);
        assert_eq!(
            overfunded.resulting_progress.clamped_progress_bps,
            MAX_CLAMPED_PROGRESS_BPS
        );
        assert!(overfunded.resulting_progress.is_completed);
        assert!(overfunded.resulting_progress.is_overfunded);
    }

    #[test]
    fn historical_reversal_replays_exact_recorded_converted_amount_regardless_of_new_rate() {
        // Day 1: Deposit $100 at 12_017.70 UZS/USD -> recorded in ledger as 1_201_770 UZS.
        let day1_rate = build_cbu_rate_pair(
            "12017.70",
            CBU_EUR_UZS,
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
        )
        .expect("day 1 rate");
        let deposit = validate_cross_currency_deposit(
            "100.00",
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
            0,
            17_000_000,
            day1_rate.numerator,
            day1_rate.denominator,
            None,
        )
        .expect("day 1 deposit");
        assert_eq!(deposit.converted_amount_minor, 1_201_770);

        let ledger = vec![LedgerEntry {
            id: "tx-fx-1".to_string(),
            goal_id: "goal-pixel".to_string(),
            kind: TransactionKind::Deposit,
            amount_minor: deposit.converted_amount_minor,
            currency: CurrencyCode::Uzs,
            reversed_transaction_id: None,
        }];

        // Day 2: Rate changes dramatically to 13_500.00 UZS/USD.
        // Reversing tx-fx-1 MUST reverse the exact recorded 1_201_770 UZS, yielding 0 UZS balance!
        let _day2_rate = build_cbu_rate_pair(
            "13500.00",
            CBU_EUR_UZS,
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
        )
        .expect("day 2 rate");

        let reversal = plan_transaction_reversal(
            "goal-pixel",
            17_000_000,
            CurrencyCode::Uzs,
            &ledger,
            "tx-fx-1",
        )
        .expect("reversal should succeed");
        assert_eq!(reversal.reversal_kind, TransactionKind::Withdrawal);
        assert_eq!(reversal.amount_minor, 1_201_770);
        assert_eq!(reversal.resulting_saved_minor, 0);

        let mut after_reversal = ledger;
        after_reversal.push(LedgerEntry {
            id: "tx-fx-1-rev".to_string(),
            goal_id: "goal-pixel".to_string(),
            kind: reversal.reversal_kind,
            amount_minor: reversal.amount_minor,
            currency: CurrencyCode::Uzs,
            reversed_transaction_id: Some("tx-fx-1".to_string()),
        });
        let replayed =
            replay_goal_ledger("goal-pixel", 17_000_000, CurrencyCode::Uzs, &after_reversal)
                .expect("replay after reversal");
        assert_eq!(replayed.saved_minor, 0);
        assert_eq!(replayed.remaining_minor, 17_000_000);
    }

    fn withdraw(
        raw_amount: &str,
        original: CurrencyCode,
        goal: CurrencyCode,
        saved_minor: i64,
    ) -> Result<super::ValidatedCrossCurrencyTransaction, ExchangeError> {
        let rate = build_cbu_rate_pair(CBU_USD_UZS, CBU_EUR_UZS, original, goal)
            .unwrap_or_else(|_| RationalRate::identity(goal));
        validate_cross_currency_transaction(
            TransactionKind::Withdrawal,
            raw_amount,
            original,
            goal,
            saved_minor,
            50_000_000,
            rate.numerator,
            rate.denominator,
            Some("  покупка  "),
        )
    }

    #[test]
    fn cross_currency_withdrawals_convert_every_supported_direction_exactly() {
        // UZS goal, USD withdrawal: 10.00 USD x 12_017.70 = 120_177 UZS.
        let usd = withdraw("10.00", CurrencyCode::Usd, CurrencyCode::Uzs, 1_000_000).unwrap();
        assert_eq!(usd.kind, TransactionKind::Withdrawal);
        assert_eq!(usd.original_amount_minor, 1_000);
        assert_eq!(usd.converted_amount_minor, 120_177);
        assert_eq!(usd.resulting_saved_minor, 879_823);
        assert_eq!(usd.normalized_note.as_deref(), Some("покупка"));
        assert_eq!((usd.rate_numerator, usd.rate_denominator), (120_177, 10));

        // UZS goal, EUR withdrawal: 1.00 EUR = 13_179.81 UZS, half-up to 13_180.
        let eur = withdraw("1.00", CurrencyCode::Eur, CurrencyCode::Uzs, 1_000_000).unwrap();
        assert_eq!(eur.converted_amount_minor, 13_180);
        assert_eq!(eur.resulting_saved_minor, 986_820);

        // USD goal, UZS withdrawal: 120_177 UZS = exactly 10.00 USD.
        let uzs = withdraw("120177", CurrencyCode::Uzs, CurrencyCode::Usd, 5_000).unwrap();
        assert_eq!(uzs.converted_amount_minor, 1_000);
        assert_eq!(uzs.resulting_saved_minor, 4_000);

        // EUR goal, USD withdrawal: 10.00 USD = 9.1182... EUR, half-up to 9.12.
        let cross = withdraw("10.00", CurrencyCode::Usd, CurrencyCode::Eur, 5_000).unwrap();
        assert_eq!(cross.converted_amount_minor, 912);
        assert_eq!(cross.resulting_saved_minor, 4_088);
        assert_eq!(cross.goal_currency, CurrencyCode::Eur);
    }

    #[test]
    fn same_currency_withdrawal_uses_identity_and_ignores_supplied_rate() {
        let result = validate_cross_currency_transaction(
            TransactionKind::Withdrawal,
            "250.50",
            CurrencyCode::Usd,
            CurrencyCode::Usd,
            100_000,
            200_000,
            0,
            0,
            None,
        )
        .unwrap();
        assert_eq!(result.converted_amount_minor, 25_050);
        assert_eq!(result.resulting_saved_minor, 74_950);
        assert_eq!((result.rate_numerator, result.rate_denominator), (1, 1));
    }

    #[test]
    fn withdrawals_cannot_exceed_the_accounting_balance() {
        assert_eq!(
            withdraw("10.00", CurrencyCode::Usd, CurrencyCode::Uzs, 120_176),
            Err(ExchangeError::Transaction(
                TransactionError::InsufficientBalance {
                    available_minor: 120_176,
                    requested_minor: 120_177,
                }
            ))
        );
        let whole = withdraw("10.00", CurrencyCode::Usd, CurrencyCode::Uzs, 120_177).unwrap();
        assert_eq!(whole.resulting_saved_minor, 0);
        assert!(matches!(
            withdraw("1", CurrencyCode::Uzs, CurrencyCode::Uzs, 0),
            Err(ExchangeError::Transaction(
                TransactionError::InsufficientBalance { .. }
            ))
        ));
    }

    #[test]
    fn withdrawal_rejects_invalid_rates_and_amounts() {
        for (numerator, denominator) in [(0, 10), (10, 0), (-5, 1), (1, -5)] {
            assert_eq!(
                validate_cross_currency_transaction(
                    TransactionKind::Withdrawal,
                    "1.00",
                    CurrencyCode::Usd,
                    CurrencyCode::Uzs,
                    1_000_000,
                    2_000_000,
                    numerator,
                    denominator,
                    None,
                ),
                Err(ExchangeError::NonPositiveRate)
            );
        }
        for raw in ["", "0", "-1.00", "1.001", "abc"] {
            assert!(matches!(
                withdraw(raw, CurrencyCode::Usd, CurrencyCode::Uzs, 1_000_000),
                Err(ExchangeError::Validation(_))
            ));
        }
    }

    #[test]
    fn withdrawal_rounding_boundary_never_deducts_zero() {
        // 1 USD = 12_000 UZS, so 1 UZS = 1/120 of a cent.
        let rate = |kind, raw: &str| {
            validate_cross_currency_transaction(
                kind,
                raw,
                CurrencyCode::Uzs,
                CurrencyCode::Usd,
                10_000,
                20_000,
                1,
                12_000,
                None,
            )
        };
        assert_eq!(
            rate(TransactionKind::Withdrawal, "59"),
            Err(ExchangeError::ConvertedAmountTooSmall)
        );
        assert_eq!(
            rate(TransactionKind::Withdrawal, "60")
                .unwrap()
                .converted_amount_minor,
            1
        );
        assert_eq!(
            rate(TransactionKind::Deposit, "59"),
            Err(ExchangeError::ConvertedAmountTooSmall)
        );
        assert_eq!(
            withdraw("1", CurrencyCode::Uzs, CurrencyCode::Usd, 5_000),
            Err(ExchangeError::ConvertedAmountTooSmall)
        );
    }

    #[test]
    fn withdrawal_conversion_overflow_is_reported_not_wrapped() {
        assert_eq!(
            validate_cross_currency_transaction(
                TransactionKind::Withdrawal,
                "1000000000000",
                CurrencyCode::Usd,
                CurrencyCode::Uzs,
                MAX_SAVED_MINOR,
                MAX_SAVED_MINOR,
                i64::MAX,
                1,
                None,
            ),
            Err(ExchangeError::ConversionOverflow)
        );
    }

    #[test]
    fn deposit_wrapper_matches_the_generic_deposit_path() {
        let rate = build_cbu_rate_pair(
            CBU_USD_UZS,
            CBU_EUR_UZS,
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
        )
        .unwrap();
        let args = ("12.34", 1_000, 2_000_000, rate.numerator, rate.denominator);
        let deposit = validate_cross_currency_deposit(
            args.0,
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
            args.1,
            args.2,
            args.3,
            args.4,
            None,
        )
        .unwrap();
        let generic = validate_cross_currency_transaction(
            TransactionKind::Deposit,
            args.0,
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
            args.1,
            args.2,
            args.3,
            args.4,
            None,
        )
        .unwrap();
        assert_eq!(generic.kind, TransactionKind::Deposit);
        assert_eq!(super::ValidatedCrossCurrencyDeposit::from(generic), deposit);
        assert_eq!(deposit.resulting_saved_minor, 1_000 + 148_298);
    }

    #[test]
    fn cross_currency_withdrawal_reversal_restores_the_recorded_amount_after_rate_changes() {
        let withdrawal =
            withdraw("10.00", CurrencyCode::Usd, CurrencyCode::Uzs, 1_000_000).unwrap();
        let ledger = vec![
            LedgerEntry {
                id: "tx-in".to_string(),
                goal_id: "goal".to_string(),
                kind: TransactionKind::Deposit,
                amount_minor: 1_000_000,
                currency: CurrencyCode::Uzs,
                reversed_transaction_id: None,
            },
            LedgerEntry {
                id: "tx-fx-out".to_string(),
                goal_id: "goal".to_string(),
                kind: TransactionKind::Withdrawal,
                amount_minor: withdrawal.converted_amount_minor,
                currency: CurrencyCode::Uzs,
                reversed_transaction_id: None,
            },
        ];
        // A much higher rate later must not influence the reversal.
        let _later = build_cbu_rate_pair(
            "15000.00",
            CBU_EUR_UZS,
            CurrencyCode::Usd,
            CurrencyCode::Uzs,
        )
        .unwrap();
        let reversal =
            plan_transaction_reversal("goal", 50_000_000, CurrencyCode::Uzs, &ledger, "tx-fx-out")
                .unwrap();
        assert_eq!(reversal.reversal_kind, TransactionKind::Deposit);
        assert_eq!(reversal.amount_minor, 120_177);
        assert_eq!(reversal.resulting_saved_minor, 1_000_000);
    }
}
