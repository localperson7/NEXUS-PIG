//! Checked integer minor-unit monetary value representation.

use crate::engine::currency::CurrencyCode;
use crate::engine::progress::SavingsError;

/// A monetary amount expressed in exact integer minor units.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct MoneyAmount {
    /// Amount in minor units (e.g., whole UZS for `CurrencyCode::Uzs`, cents for USD/EUR).
    pub minor_units: i64,
    /// Currency associated with this amount.
    pub currency: CurrencyCode,
}

impl MoneyAmount {
    /// Creates a new [`MoneyAmount`] with any signed minor-unit value.
    #[must_use]
    pub const fn new(minor_units: i64, currency: CurrencyCode) -> Self {
        Self {
            minor_units,
            currency,
        }
    }

    /// Creates a [`MoneyAmount`] validated to be non-negative (`>= 0`).
    ///
    /// # Errors
    /// Returns [`SavingsError::NegativeSavedAmount`] if `minor_units < 0`.
    pub const fn non_negative(
        minor_units: i64,
        currency: CurrencyCode,
    ) -> Result<Self, SavingsError> {
        if minor_units < 0 {
            return Err(SavingsError::NegativeSavedAmount);
        }
        Ok(Self {
            minor_units,
            currency,
        })
    }

    /// Creates a [`MoneyAmount`] validated to be strictly positive (`> 0`).
    ///
    /// # Errors
    /// Returns [`SavingsError::NonPositiveTargetAmount`] if `minor_units <= 0`.
    pub const fn positive(minor_units: i64, currency: CurrencyCode) -> Result<Self, SavingsError> {
        if minor_units <= 0 {
            return Err(SavingsError::NonPositiveTargetAmount);
        }
        Ok(Self {
            minor_units,
            currency,
        })
    }

    /// Performs checked addition using `i128` intermediate arithmetic and
    /// verifying that both operands share the same currency.
    ///
    /// # Errors
    /// - Returns [`SavingsError::CurrencyMismatch`] when currencies differ.
    /// - Returns [`SavingsError::ArithmeticOverflow`] when the sum does not fit in `i64`.
    pub fn checked_add(self, rhs: Self) -> Result<Self, SavingsError> {
        if self.currency != rhs.currency {
            return Err(SavingsError::CurrencyMismatch);
        }

        let sum = i128::from(self.minor_units) + i128::from(rhs.minor_units);
        let minor_units = i64::try_from(sum).map_err(|_| SavingsError::ArithmeticOverflow)?;
        Ok(Self {
            minor_units,
            currency: self.currency,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::MoneyAmount;
    use crate::engine::currency::CurrencyCode;
    use crate::engine::progress::SavingsError;

    #[test]
    fn checked_constructors_validate_bounds() {
        assert_eq!(
            MoneyAmount::non_negative(0, CurrencyCode::Uzs),
            Ok(MoneyAmount::new(0, CurrencyCode::Uzs))
        );
        assert_eq!(
            MoneyAmount::non_negative(-1, CurrencyCode::Uzs),
            Err(SavingsError::NegativeSavedAmount)
        );
        assert_eq!(
            MoneyAmount::positive(100, CurrencyCode::Usd),
            Ok(MoneyAmount::new(100, CurrencyCode::Usd))
        );
        assert_eq!(
            MoneyAmount::positive(0, CurrencyCode::Usd),
            Err(SavingsError::NonPositiveTargetAmount)
        );
        assert_eq!(
            MoneyAmount::positive(-50, CurrencyCode::Eur),
            Err(SavingsError::NonPositiveTargetAmount)
        );
    }

    #[test]
    fn checked_add_enforces_currency_and_overflow() {
        let a = MoneyAmount::new(4_250_000, CurrencyCode::Uzs);
        let b = MoneyAmount::new(12_750_000, CurrencyCode::Uzs);
        assert_eq!(
            a.checked_add(b),
            Ok(MoneyAmount::new(17_000_000, CurrencyCode::Uzs))
        );

        let usd = MoneyAmount::new(100, CurrencyCode::Usd);
        assert_eq!(a.checked_add(usd), Err(SavingsError::CurrencyMismatch));

        let max = MoneyAmount::new(i64::MAX, CurrencyCode::Uzs);
        let one = MoneyAmount::new(1, CurrencyCode::Uzs);
        assert_eq!(max.checked_add(one), Err(SavingsError::ArithmeticOverflow));
    }
}
