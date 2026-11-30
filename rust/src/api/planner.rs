//! Synchronous Flutter bridge for scheduling and tracking a savings plan.

use super::savings::CurrencyDto;
use crate::engine::planner::{
    PlanInput, PlanPoint, PlanProgress, PlanRecommendation, PlanStatus, ScheduleFrequency,
    TransactionDelta,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlannerFrequencyDto {
    Daily,
    Weekly,
    Monthly,
}

impl From<PlannerFrequencyDto> for ScheduleFrequency {
    fn from(value: PlannerFrequencyDto) -> Self {
        match value {
            PlannerFrequencyDto::Daily => Self::Daily,
            PlannerFrequencyDto::Weekly => Self::Weekly,
            PlannerFrequencyDto::Monthly => Self::Monthly,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PlannerInputDto {
    pub target_minor: i64,
    pub saved_minor: i64,
    pub currency: CurrencyDto,
    /// Local calendar date represented as YYYYMMDD.
    pub today: i32,
    /// First eligible local date and the weekly/monthly schedule anchor.
    pub start_date: i32,
    /// Last eligible local date, inclusive.
    pub deadline: i32,
    pub frequency: PlannerFrequencyDto,
}

impl From<PlannerInputDto> for PlanInput {
    fn from(value: PlannerInputDto) -> Self {
        Self {
            target_minor: value.target_minor,
            saved_minor: value.saved_minor,
            currency: value.currency.into(),
            today: value.today,
            start_date: value.start_date,
            deadline: value.deadline,
            frequency: value.frequency.into(),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PlannerPointDto {
    pub date: i32,
    /// Cumulative balance in the goal currency's minor units.
    pub amount_minor: i64,
}

impl From<PlanPoint> for PlannerPointDto {
    fn from(value: PlanPoint) -> Self {
        Self {
            date: value.date,
            amount_minor: value.amount_minor,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlannerRecommendationDto {
    pub remaining_minor: i64,
    pub contribution_count: u32,
    /// Rounded-up regular amount. Individual installments may be smaller.
    pub regular_minor: i64,
    /// Number of initial opportunities paying the rounded-up regular amount.
    pub regular_count: u32,
    pub final_minor: i64,
    pub next_date: Option<i32>,
    pub next_minor: i64,
    pub is_complete: bool,
    pub is_overfunded: bool,
    pub is_feasible: bool,
    pub is_deadline_passed: bool,
    /// Sampled cumulative trajectory, with exact start and end values.
    pub schedule: Vec<PlannerPointDto>,
}

impl From<PlanRecommendation> for PlannerRecommendationDto {
    fn from(value: PlanRecommendation) -> Self {
        Self {
            remaining_minor: value.remaining_minor,
            contribution_count: value.contribution_count,
            regular_minor: value.regular_minor,
            regular_count: value.regular_count,
            final_minor: value.final_minor,
            next_date: value.next_date,
            next_minor: value.next_minor,
            is_complete: value.is_complete,
            is_overfunded: value.is_overfunded,
            is_feasible: value.is_feasible,
            is_deadline_passed: value.is_deadline_passed,
            schedule: value
                .schedule
                .into_iter()
                .map(PlannerPointDto::from)
                .collect(),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PlannerTransactionDto {
    pub date: i32,
    /// Signed ledger amount in the goal currency's minor units.
    pub delta_minor: i64,
}

impl From<PlannerTransactionDto> for TransactionDelta {
    fn from(value: PlannerTransactionDto) -> Self {
        Self {
            date: value.date,
            delta_minor: value.delta_minor,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlannerProgressInputDto {
    /// Immutable inputs from the accepted plan revision.
    pub baseline: PlannerInputDto,
    pub current_date: i32,
    pub current_target_minor: i64,
    pub current_saved_minor: i64,
    /// Genuine ledger movements after the baseline, including reversals.
    pub transactions: Vec<PlannerTransactionDto>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlannerStatusDto {
    OnTrack,
    Ahead,
    Behind,
    Completed,
    DeadlinePassed,
}

impl From<PlanStatus> for PlannerStatusDto {
    fn from(value: PlanStatus) -> Self {
        match value {
            PlanStatus::OnTrack => Self::OnTrack,
            PlanStatus::Ahead => Self::Ahead,
            PlanStatus::Behind => Self::Behind,
            PlanStatus::Completed => Self::Completed,
            PlanStatus::DeadlinePassed => Self::DeadlinePassed,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlannerProgressDto {
    pub planned_minor: i64,
    pub actual_minor: i64,
    pub difference_minor: i64,
    pub status: PlannerStatusDto,
    pub planned: Vec<PlannerPointDto>,
    pub actual: Vec<PlannerPointDto>,
}

impl From<PlanProgress> for PlannerProgressDto {
    fn from(value: PlanProgress) -> Self {
        Self {
            planned_minor: value.planned_minor,
            actual_minor: value.actual_minor,
            difference_minor: value.difference_minor,
            status: value.status.into(),
            planned: value
                .planned
                .into_iter()
                .map(PlannerPointDto::from)
                .collect(),
            actual: value
                .actual
                .into_iter()
                .map(PlannerPointDto::from)
                .collect(),
        }
    }
}

/// Returns the current recommendation in the goal's accounting currency.
#[flutter_rust_bridge::frb(sync)]
pub fn calculate_savings_plan_api(
    input: PlannerInputDto,
) -> Result<PlannerRecommendationDto, String> {
    crate::engine::planner::recommend(input.into())
        .map(PlannerRecommendationDto::from)
        .map_err(|error| error.to_string())
}

/// Compares the accepted schedule with cumulative real ledger movements.
#[flutter_rust_bridge::frb(sync)]
pub fn evaluate_savings_plan_api(
    input: PlannerProgressInputDto,
) -> Result<PlannerProgressDto, String> {
    crate::engine::planner::evaluate(
        input.baseline.into(),
        input.current_date,
        input.current_target_minor,
        input.current_saved_minor,
        input.transactions.into_iter().map(TransactionDelta::from),
    )
    .map(PlannerProgressDto::from)
    .map_err(|error| error.to_string())
}
