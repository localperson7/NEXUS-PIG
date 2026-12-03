//! Supported currencies and their minor-unit metadata.

use std::fmt;

/// ISO-4217 currencies supported by the NEXUS PIG calculation engine.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum CurrencyCode {
    /// Uzbekistan Som (0 decimal places; 1 minor unit = 1 UZS).
    Uzs,
    /// United States Dollar (2 decimal places; 1 minor unit = 1 cent).
    Usd,
    /// Euro (2 decimal places; 1 minor unit = 1 cent).
    Eur,
    /// Russian ruble (2 decimal places).
    Rub,
    /// Belarusian ruble (2 decimal places).
    Byn,
}

impl CurrencyCode {
    /// Returns the uppercase ISO-4217 alphabetic currency code.
    #[must_use]
    pub const fn code(self) -> &'static str {
        match self {
            Self::Uzs => "UZS",
            Self::Usd => "USD",
            Self::Eur => "EUR",
            Self::Rub => "RUB",
            Self::Byn => "BYN",
        }
    }

    /// Returns the number of fractional decimal places for minor units.
    #[must_use]
    pub const fn decimal_places(self) -> u8 {
        match self {
            Self::Uzs => 0,
            Self::Usd | Self::Eur | Self::Rub | Self::Byn => 2,
        }
    }

    /// Returns the display symbol for the currency.
    #[must_use]
    pub const fn symbol(self) -> &'static str {
        match self {
            Self::Uzs => "so'm",
            Self::Usd => "$",
            Self::Eur => "€",
            Self::Rub => "₽",
            Self::Byn => "Br",
        }
    }
}

impl fmt::Display for CurrencyCode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.code())
    }
}

#[cfg(test)]
mod tests {
    use super::CurrencyCode;

    #[test]
    fn currency_metadata_matches_minor_unit_specs() {
        assert_eq!(CurrencyCode::Uzs.code(), "UZS");
        assert_eq!(CurrencyCode::Uzs.decimal_places(), 0);
        assert_eq!(CurrencyCode::Uzs.symbol(), "so'm");
        assert_eq!(CurrencyCode::Uzs.to_string(), "UZS");

        assert_eq!(CurrencyCode::Usd.code(), "USD");
        assert_eq!(CurrencyCode::Usd.decimal_places(), 2);
        assert_eq!(CurrencyCode::Usd.symbol(), "$");
        assert_eq!(CurrencyCode::Usd.to_string(), "USD");

        assert_eq!(CurrencyCode::Eur.code(), "EUR");
        assert_eq!(CurrencyCode::Eur.decimal_places(), 2);
        assert_eq!(CurrencyCode::Eur.symbol(), "€");
        assert_eq!(CurrencyCode::Eur.to_string(), "EUR");

        assert_eq!(CurrencyCode::Rub.code(), "RUB");
        assert_eq!(CurrencyCode::Rub.decimal_places(), 2);
        assert_eq!(CurrencyCode::Rub.symbol(), "₽");
        assert_eq!(CurrencyCode::Byn.code(), "BYN");
        assert_eq!(CurrencyCode::Byn.decimal_places(), 2);
        assert_eq!(CurrencyCode::Byn.symbol(), "Br");
    }
}
