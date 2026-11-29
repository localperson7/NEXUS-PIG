//! NEXUS PIG financial calculation core.
//!
//! All monetary values are represented in integer minor units (`i64`) with
//! widened `i128`/`u128` intermediate arithmetic to prevent floating-point
//! rounding drift and intermediate overflow.

mod frb_generated; /* AUTO INJECTED BY flutter_rust_bridge. */

pub mod api;
pub mod engine;
