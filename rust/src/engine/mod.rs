//! Core financial domain models and integer-safe calculation routines.

pub mod currency;
pub mod exchange;
pub mod history;
pub mod money;
pub mod planner;
pub mod progress;
pub mod transactions;
pub mod validation;

pub use currency::CurrencyCode;
pub use exchange::{
    build_cbu_quoted_rate_pair, build_cbu_rate_pair, convert_goal_display, convert_minor_units,
    format_rate_display, parse_decimal_rate_to_rational, validate_cross_currency_deposit,
    validate_cross_currency_transaction, ConvertedGoalDisplay, ExchangeError, RationalRate,
    ValidatedCrossCurrencyDeposit, ValidatedCrossCurrencyTransaction, MAX_RATE_DECIMAL_PLACES,
};
pub use money::MoneyAmount;
pub use progress::{
    calculate_goal_progress, calculate_portfolio_summary, GoalInput, GoalProgressSnapshot,
    PortfolioSummarySnapshot, SavingsError, BASIS_POINTS_SCALE, MAX_CLAMPED_PROGRESS_BPS,
};
pub use transactions::{
    plan_transaction_reversal, replay_goal_ledger, validate_note, validate_transaction,
    LedgerEntry, ReversalPlan, TransactionError, TransactionKind, ValidatedTransaction,
    MAX_SAVED_MINOR, MAX_TRANSACTION_NOTE_CHARS,
};
pub use validation::{
    parse_target_amount, validate_goal_name, ValidationError, MAX_GOAL_NAME_CHARS, MAX_TARGET_MINOR,
};
