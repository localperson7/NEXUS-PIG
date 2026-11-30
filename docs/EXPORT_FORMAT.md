# NEXUS PIG — JSON export format

`format: "nexus-pig-export"`, `schema_version: 1` (Stage 06).

The export is created only when the user presses **Настройки → Экспорт в JSON**
and chooses where to save the file. Nothing is uploaded. Building the export is
read-only: it reads one consistent SQLite snapshot inside a transaction and
never modifies a record. The file is written to a temporary `.part` file and
renamed into place; an existing file is replaced only after explicit
confirmation.

## Money

* Every amount is an integer in the currency's minor unit (`*_minor`).
* `currencies` lists the minor-unit digits: `UZS: 0`, `USD: 2`, `EUR: 2`.
* Each amount is repeated as an exact decimal string (`amount`, `target`,
  `saved`, `original_regular`) built from the integer, never from a float.
* Amounts in different currencies are never added together.

## Top level

| Field | Meaning |
| --- | --- |
| `format`, `schema_version` | Identify this document format |
| `exported_at` | UTC ISO-8601 time of the export |
| `app` | `name`, `version` (from build metadata), `rust_core`, `database_schema` |
| `currencies` | Minor-unit digits per currency |
| `notes` | Human-readable caveats |
| `goals` | All goals |
| `transactions` | The full ledger, oldest first, including reversals |
| `savings_plans` | Every accepted plan revision |

## `goals[]`

`id`, `name`, `currency` (accounting currency), `target_minor`, `target`,
`saved_minor`, `saved`, `deadline` (`YYYY-MM-DD` or null), `is_featured`,
`has_image`, `created_at`, `updated_at`.

Image files and their device paths are **not** exported; `has_image` only says
whether the goal had a photo.

## `transactions[]`

| Field | Meaning |
| --- | --- |
| `id`, `goal_id` | Identifiers |
| `kind` | `deposit` or `withdrawal` — the effect on the goal balance |
| `amount_minor`, `amount`, `currency` | Recorded change in the goal's accounting currency |
| `note` | Optional user note |
| `created_at` | UTC ISO-8601 time the entry was recorded |
| `reverses_transaction_id` | Set on a compensating entry; points to the cancelled row |
| `original` | For cross-currency entries: `amount_minor`, `amount`, `currency` as entered |
| `rate` | For cross-currency entries: `numerator`, `denominator`, `display`, `provider`, `effective_at`, `retrieved_at` |

`original` and `rate` describe the historical snapshot used when the entry was
recorded. `amount_minor` is the exact accounting amount computed by the Rust
core at that time; it is never recalculated with a later rate.

Example: withdrawing 10.00 USD from a UZS goal at 12 017.70 UZS per USD gives
`kind: "withdrawal"`, `amount_minor: 120177`, `currency: "UZS"`,
`original: {amount_minor: 1000, amount: "10.00", currency: "USD"}`,
`rate: {numerator: 120177, denominator: 10, …}`.

Internal idempotency keys are not exported.

## `savings_plans[]`

`id`, `goal_id`, `revision`, `created_at`, `baseline_date`,
`baseline_target_minor`, `baseline_saved_minor`, `currency`, `start_date`,
`deadline`, `frequency` (`daily`/`weekly`/`monthly`), `schedule_version`,
`original_regular_minor`, `original_regular`, `follows_goal_deadline`.

## Not included

Goal images, the exchange-rate cache and interface preferences. There is no
import: restoring from this file is intentionally not implemented yet.
