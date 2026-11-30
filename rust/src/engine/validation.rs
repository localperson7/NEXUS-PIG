//! Goal name validation and integer-safe target amount parsing for Goal Studio.

use std::error::Error;
use std::fmt;

use crate::engine::currency::CurrencyCode;
use crate::engine::money::MoneyAmount;

/// Maximum number of Unicode scalar values allowed in a goal name.
pub const MAX_GOAL_NAME_CHARS: usize = 60;

/// Maximum allowed target amount in minor units to guarantee overflow-safe
/// portfolio aggregation while comfortably supporting large UZS targets.
pub const MAX_TARGET_MINOR: i64 = 900_000_000_000_000;

/// Validation errors returned when checking goal names or parsing target amounts.
///
/// User-facing Russian messages are defined directly in [`fmt::Display`] so
/// downstream UI layers do not duplicate validation copy.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ValidationError {
    /// Goal name was empty or contained only whitespace.
    EmptyName,
    /// Goal name exceeded [`MAX_GOAL_NAME_CHARS`].
    NameTooLong {
        /// Maximum permitted character count.
        max_chars: usize,
        /// Actual character count after trimming.
        actual_chars: usize,
    },
    /// Goal name contained ASCII or Unicode control characters.
    InvalidNameCharacters,
    /// Amount input was empty after stripping grouping separators.
    EmptyAmount,
    /// Amount input had a leading minus sign.
    NegativeAmount,
    /// Amount parsed to zero.
    ZeroAmount,
    /// Amount string was not a valid decimal/integer representation.
    InvalidAmountFormat,
    /// Fractional part was provided for a zero-decimal currency (e.g., UZS).
    FractionalNotAllowedForCurrency {
        /// Currency that disallows fractional digits.
        currency: CurrencyCode,
    },
    /// Fractional part had more digits than permitted by the currency.
    TooManyDecimalPlaces {
        /// Maximum decimal places allowed for the currency.
        max_decimals: u8,
    },
    /// Parsed amount exceeded [`MAX_TARGET_MINOR`].
    AmountTooLarge {
        /// Maximum permitted minor-unit amount.
        max_minor: i64,
    },
}

impl fmt::Display for ValidationError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::EmptyName => f.write_str("Введите название цели, например: Google Pixel 11 Pro"),
            Self::NameTooLong {
                max_chars,
                actual_chars,
            } => write!(
                f,
                "Название слишком длинное: {actual_chars} из {max_chars} символов"
            ),
            Self::InvalidNameCharacters => {
                f.write_str("Название содержит недопустимые управляющие символы")
            }
            Self::EmptyAmount => f.write_str("Укажите целевую сумму больше нуля"),
            Self::NegativeAmount => f.write_str("Целевая сумма не может быть отрицательной"),
            Self::ZeroAmount => f.write_str("Целевая сумма должна быть больше нуля"),
            Self::InvalidAmountFormat => {
                f.write_str("Введите корректное число, например: 17 000 000 или 1 250.50")
            }
            Self::FractionalNotAllowedForCurrency { currency } => {
                write!(f, "Для {} укажите целую сумму без копеек", currency.code())
            }
            Self::TooManyDecimalPlaces { max_decimals } => {
                write!(f, "Укажите не более {max_decimals} знаков после запятой")
            }
            Self::AmountTooLarge { .. } => f.write_str("Сумма превышает допустимый лимит"),
        }
    }
}

impl Error for ValidationError {}

/// Validates and normalizes a savings goal name.
///
/// Leading and trailing whitespace is trimmed, control characters are rejected,
/// and the character count is bounded by [`MAX_GOAL_NAME_CHARS`].
///
/// # Errors
/// - [`ValidationError::EmptyName`] if the trimmed name is empty.
/// - [`ValidationError::InvalidNameCharacters`] if any character satisfies `char::is_control`.
/// - [`ValidationError::NameTooLong`] if the character count exceeds [`MAX_GOAL_NAME_CHARS`].
pub fn validate_goal_name(raw: &str) -> Result<String, ValidationError> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(ValidationError::EmptyName);
    }

    if trimmed.chars().any(char::is_control) {
        return Err(ValidationError::InvalidNameCharacters);
    }

    let actual_chars = trimmed.chars().count();
    if actual_chars > MAX_GOAL_NAME_CHARS {
        return Err(ValidationError::NameTooLong {
            max_chars: MAX_GOAL_NAME_CHARS,
            actual_chars,
        });
    }

    Ok(trimmed.to_string())
}

/// Splits an unsigned numeric string into `(integer_part, optional_fractional_part)`.
///
/// Accepts at most one decimal separator (`'.'` or `','`), requires all other
/// bytes to be ASCII digits, rejects empty fractional parts (such as `"100."`),
/// and requires at least one digit overall.
fn split_unsigned_decimal(input: &str) -> Result<(&str, Option<&str>), ValidationError> {
    if input.is_empty() {
        return Err(ValidationError::InvalidAmountFormat);
    }

    let mut separator_index: Option<usize> = None;
    for (idx, byte) in input.bytes().enumerate() {
        match byte {
            b'0'..=b'9' => {}
            b'.' | b',' => {
                if separator_index.is_some() {
                    return Err(ValidationError::InvalidAmountFormat);
                }
                separator_index = Some(idx);
            }
            _ => return Err(ValidationError::InvalidAmountFormat),
        }
    }

    if let Some(sep_idx) = separator_index {
        let int_part = &input[..sep_idx];
        let frac_part = &input[sep_idx + 1..];
        if frac_part.is_empty() {
            return Err(ValidationError::InvalidAmountFormat);
        }
        Ok((int_part, Some(frac_part)))
    } else {
        Ok((input, None))
    }
}

/// Parses a user-entered target amount string into an exact integer [`MoneyAmount`].
///
/// Uses strict `i128` integer accumulation with zero floating-point arithmetic.
/// Regular spaces (`' '`), non-breaking spaces (`'\u{00A0}'`), narrow
/// non-breaking spaces (`'\u{202F}'`), and underscores (`'_'`) are stripped as
/// visual digit-grouping separators before parsing.
///
/// # Errors
/// - [`ValidationError::EmptyAmount`] if nothing remains after stripping separators.
/// - [`ValidationError::NegativeAmount`] if a leading `'-'` precedes a valid numeric string.
/// - [`ValidationError::InvalidAmountFormat`] for non-numeric characters, multiple
///   separators, trailing decimal points (e.g. `"100."`), or malformed signs.
/// - [`ValidationError::FractionalNotAllowedForCurrency`] if a fractional part is
///   supplied for a zero-decimal currency such as [`CurrencyCode::Uzs`].
/// - [`ValidationError::TooManyDecimalPlaces`] if more fractional digits are provided
///   than `currency.decimal_places()`.
/// - [`ValidationError::ZeroAmount`] if the parsed value equals `0`.
/// - [`ValidationError::AmountTooLarge`] if the parsed value exceeds [`MAX_TARGET_MINOR`].
pub fn parse_target_amount(
    raw: &str,
    currency: CurrencyCode,
) -> Result<MoneyAmount, ValidationError> {
    let cleaned: String = raw
        .chars()
        .filter(|&ch| !matches!(ch, ' ' | '\u{00A0}' | '\u{202F}' | '_'))
        .collect();

    if cleaned.is_empty() {
        return Err(ValidationError::EmptyAmount);
    }

    if let Some(rest) = cleaned.strip_prefix('-') {
        let _ = split_unsigned_decimal(rest)?;
        return Err(ValidationError::NegativeAmount);
    }

    let (int_part, frac_part) = split_unsigned_decimal(&cleaned)?;

    let max_decimals = currency.decimal_places();
    if max_decimals == 0 {
        if frac_part.is_some() {
            return Err(ValidationError::FractionalNotAllowedForCurrency { currency });
        }
    } else if let Some(frac) = frac_part {
        if frac.len() > usize::from(max_decimals) {
            return Err(ValidationError::TooManyDecimalPlaces { max_decimals });
        }
    }

    let mut integer_major: i128 = 0;
    for byte in int_part.bytes() {
        let digit = i128::from(byte - b'0');
        integer_major = integer_major
            .checked_mul(10)
            .and_then(|value| value.checked_add(digit))
            .ok_or(ValidationError::AmountTooLarge {
                max_minor: MAX_TARGET_MINOR,
            })?;
    }

    let scale = 10_i128.pow(u32::from(max_decimals));
    let mut frac_minor: i128 = 0;
    if let Some(frac) = frac_part {
        for byte in frac.bytes() {
            let digit = i128::from(byte - b'0');
            frac_minor = frac_minor
                .checked_mul(10)
                .and_then(|value| value.checked_add(digit))
                .ok_or(ValidationError::AmountTooLarge {
                    max_minor: MAX_TARGET_MINOR,
                })?;
        }
        let frac_len = u32::try_from(frac.len()).map_err(|_| ValidationError::AmountTooLarge {
            max_minor: MAX_TARGET_MINOR,
        })?;
        let pad_pow = u32::from(max_decimals) - frac_len;
        frac_minor = frac_minor.checked_mul(10_i128.pow(pad_pow)).ok_or(
            ValidationError::AmountTooLarge {
                max_minor: MAX_TARGET_MINOR,
            },
        )?;
    }

    let total_minor = integer_major
        .checked_mul(scale)
        .and_then(|value| value.checked_add(frac_minor))
        .ok_or(ValidationError::AmountTooLarge {
            max_minor: MAX_TARGET_MINOR,
        })?;

    if total_minor == 0 {
        return Err(ValidationError::ZeroAmount);
    }

    if total_minor > i128::from(MAX_TARGET_MINOR) {
        return Err(ValidationError::AmountTooLarge {
            max_minor: MAX_TARGET_MINOR,
        });
    }

    let minor_i64 = i64::try_from(total_minor).map_err(|_| ValidationError::AmountTooLarge {
        max_minor: MAX_TARGET_MINOR,
    })?;

    MoneyAmount::positive(minor_i64, currency).map_err(|_| ValidationError::ZeroAmount)
}

#[cfg(test)]
mod tests {
    use super::{
        parse_target_amount, validate_goal_name, ValidationError, MAX_GOAL_NAME_CHARS,
        MAX_TARGET_MINOR,
    };
    use crate::engine::currency::CurrencyCode;
    use crate::engine::money::MoneyAmount;

    #[test]
    fn validate_goal_name_accepts_valid_and_cyrillic_names() {
        assert_eq!(
            validate_goal_name("  Google Pixel 11 Pro  "),
            Ok("Google Pixel 11 Pro".to_string())
        );
        assert_eq!(
            validate_goal_name("Отпуск в Самарканде 2027"),
            Ok("Отпуск в Самарканде 2027".to_string())
        );

        let exact_max: String = "А".repeat(MAX_GOAL_NAME_CHARS);
        assert_eq!(validate_goal_name(&exact_max), Ok(exact_max));
    }

    #[test]
    fn validate_goal_name_rejects_empty_long_and_control_chars() {
        assert_eq!(validate_goal_name(""), Err(ValidationError::EmptyName));
        assert_eq!(
            validate_goal_name("   \t  "),
            Err(ValidationError::EmptyName)
        );
        assert_eq!(
            ValidationError::EmptyName.to_string(),
            "Введите название цели, например: Google Pixel 11 Pro"
        );

        let too_long: String = "Я".repeat(MAX_GOAL_NAME_CHARS + 1);
        let err = validate_goal_name(&too_long).expect_err("61 Cyrillic chars must fail");
        assert_eq!(
            err,
            ValidationError::NameTooLong {
                max_chars: MAX_GOAL_NAME_CHARS,
                actual_chars: MAX_GOAL_NAME_CHARS + 1,
            }
        );
        assert_eq!(
            err.to_string(),
            "Название слишком длинное: 61 из 60 символов"
        );

        assert_eq!(
            validate_goal_name("Pixel\n11"),
            Err(ValidationError::InvalidNameCharacters)
        );
        assert_eq!(
            validate_goal_name("Pixel\u{0000}Pro"),
            Err(ValidationError::InvalidNameCharacters)
        );
    }

    #[test]
    fn parse_uzs_integer_amounts_with_grouping_separators() {
        assert_eq!(
            parse_target_amount("17 000 000", CurrencyCode::Uzs),
            Ok(MoneyAmount::new(17_000_000, CurrencyCode::Uzs))
        );
        assert_eq!(
            parse_target_amount("17\u{00A0}000\u{202F}000", CurrencyCode::Uzs),
            Ok(MoneyAmount::new(17_000_000, CurrencyCode::Uzs))
        );
        assert_eq!(
            parse_target_amount("17_000_000", CurrencyCode::Uzs),
            Ok(MoneyAmount::new(17_000_000, CurrencyCode::Uzs))
        );
    }

    #[test]
    fn parse_uzs_rejects_fractional_values() {
        let err_nonzero = parse_target_amount("17000.50", CurrencyCode::Uzs)
            .expect_err("UZS must reject fractional decimals");
        assert_eq!(
            err_nonzero,
            ValidationError::FractionalNotAllowedForCurrency {
                currency: CurrencyCode::Uzs,
            }
        );
        assert_eq!(
            err_nonzero.to_string(),
            "Для UZS укажите целую сумму без копеек"
        );

        assert_eq!(
            parse_target_amount("100.00", CurrencyCode::Uzs),
            Err(ValidationError::FractionalNotAllowedForCurrency {
                currency: CurrencyCode::Uzs,
            })
        );
        assert_eq!(
            parse_target_amount("100,00", CurrencyCode::Uzs),
            Err(ValidationError::FractionalNotAllowedForCurrency {
                currency: CurrencyCode::Uzs,
            })
        );
    }

    #[test]
    fn parse_usd_and_eur_whole_and_decimal_amounts() {
        assert_eq!(
            parse_target_amount("1 250", CurrencyCode::Usd),
            Ok(MoneyAmount::new(125_000, CurrencyCode::Usd))
        );
        assert_eq!(
            parse_target_amount("1 250.5", CurrencyCode::Usd),
            Ok(MoneyAmount::new(125_050, CurrencyCode::Usd))
        );
        assert_eq!(
            parse_target_amount("1 250,05", CurrencyCode::Eur),
            Ok(MoneyAmount::new(125_005, CurrencyCode::Eur))
        );
        assert_eq!(
            parse_target_amount("0.99", CurrencyCode::Usd),
            Ok(MoneyAmount::new(99, CurrencyCode::Usd))
        );
    }

    #[test]
    fn parse_usd_and_eur_rejects_more_than_two_decimal_places() {
        let err = parse_target_amount("12.345", CurrencyCode::Usd)
            .expect_err("USD must reject 3 decimal places");
        assert_eq!(
            err,
            ValidationError::TooManyDecimalPlaces { max_decimals: 2 }
        );
        assert_eq!(err.to_string(), "Укажите не более 2 знаков после запятой");

        assert_eq!(
            parse_target_amount("12,345", CurrencyCode::Eur),
            Err(ValidationError::TooManyDecimalPlaces { max_decimals: 2 })
        );
    }

    #[test]
    fn parse_target_amount_rejects_empty_zero_negative_malformed_and_overflow() {
        assert_eq!(
            parse_target_amount("   ", CurrencyCode::Uzs),
            Err(ValidationError::EmptyAmount)
        );
        assert_eq!(
            parse_target_amount("0", CurrencyCode::Uzs),
            Err(ValidationError::ZeroAmount)
        );
        assert_eq!(
            parse_target_amount("0.00", CurrencyCode::Usd),
            Err(ValidationError::ZeroAmount)
        );
        assert_eq!(
            parse_target_amount("-500", CurrencyCode::Uzs),
            Err(ValidationError::NegativeAmount)
        );
        assert_eq!(
            parse_target_amount("-12.50", CurrencyCode::Usd),
            Err(ValidationError::NegativeAmount)
        );
        assert_eq!(
            parse_target_amount("-abc", CurrencyCode::Uzs),
            Err(ValidationError::InvalidAmountFormat)
        );
        assert_eq!(
            parse_target_amount("abc", CurrencyCode::Usd),
            Err(ValidationError::InvalidAmountFormat)
        );
        assert_eq!(
            parse_target_amount("1.2.3", CurrencyCode::Usd),
            Err(ValidationError::InvalidAmountFormat)
        );
        assert_eq!(
            parse_target_amount("100.", CurrencyCode::Usd),
            Err(ValidationError::InvalidAmountFormat)
        );
        assert_eq!(
            parse_target_amount("100.", CurrencyCode::Uzs),
            Err(ValidationError::InvalidAmountFormat)
        );
        assert_eq!(
            parse_target_amount("+100", CurrencyCode::Usd),
            Err(ValidationError::InvalidAmountFormat)
        );
        assert_eq!(
            parse_target_amount("999999999999999999999", CurrencyCode::Uzs),
            Err(ValidationError::AmountTooLarge {
                max_minor: MAX_TARGET_MINOR,
            })
        );
        assert_eq!(
            parse_target_amount("900000000000000", CurrencyCode::Uzs),
            Ok(MoneyAmount::new(MAX_TARGET_MINOR, CurrencyCode::Uzs))
        );
        assert_eq!(
            parse_target_amount("900000000000001", CurrencyCode::Uzs),
            Err(ValidationError::AmountTooLarge {
                max_minor: MAX_TARGET_MINOR,
            })
        );
    }
}
