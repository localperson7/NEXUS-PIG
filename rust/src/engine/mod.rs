//! Core financial domain models and integer-safe calculation routines.

pub mod currency;
pub mod money;
pub mod progress;

pub use currency::CurrencyCode;
pub use money::MoneyAmount;
pub use progress::{
    calculate_goal_progress, calculate_portfolio_summary, GoalInput, GoalProgressSnapshot,
    PortfolioSummarySnapshot, SavingsError, BASIS_POINTS_SCALE, MAX_CLAMPED_PROGRESS_BPS,
};
