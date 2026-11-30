# NEXUS PIG — Local-First Data Architecture (Stages 02–04)

## 1. Privacy & Local-First Guarantees

- **Local-First by Design:** All savings goals, auditable transaction ledger rows, cached exchange-rate pairs, and goal cover images live exclusively in app-private local storage on the user's device.
- **Minimal, Transparent Network Access (Stage 04):** The app makes outbound HTTPS requests solely to the official public Central Bank of Uzbekistan JSON endpoint (`https://cbu.uz/en/arkhiv-kursov-valyut/json/`) with zero API keys, zero analytics/telemetry, zero crash reporting, and zero cloud sync. Native balances and same-currency operations remain available offline. Cross-currency operations require a cached rate.
- **Zero Invented Contributions & Zero Invented Rates:** Every newly created goal starts with `saved_minor = 0`. Balance changes occur solely through validated ledger entries. If no cached rate exists for a pair, display conversion returns `null` rather than inventing or approximating a rate.
- **Single Source of Financial Truth (Rust FFI):** All goal-name validation, amount parsing, transaction validation, chronological ledger replay, reversal planning, CBU rational rate-pair construction, exact rational currency conversion (Half-Up rounding), display conversion, and cross-currency deposit validation execute in Rust (`nexus_pig_core`) via `SavingsCalculationEngine` (`RustSavingsEngine`). Dart never duplicates financial math or uses floating-point arithmetic on money or exchange rates.

---

## 2. SQLite Storage & Platform Initialization

- **Engine:** `sqflite` on Android/iOS; `sqflite_common_ffi` on Linux, Windows, macOS, and unit/integration tests (`GoalsDatabase.ensurePlatformFactoryInitialized()`).
- **Default Location:** `<ApplicationSupportDirectory>/nexus_pig_goals.db` (resolved via `path_provider`), or an explicit `customPath` for isolated tests.
- **Connection Pragmas:**
  - `PRAGMA foreign_keys = ON;` (enforces `ON DELETE CASCADE` from `goals` to `transactions` and reversal self-references)
  - `PRAGMA journal_mode = WAL;` (enabled on file-backed databases, gracefully skipped for `:memory:`).

---

## 3. Schema Evolution (`v1 -> v2 -> v3`)

### Schema Version 1 (`goals` — Stage 02)

```sql
CREATE TABLE goals (
  id TEXT PRIMARY KEY NOT NULL,
  name TEXT NOT NULL,
  target_minor INTEGER NOT NULL CHECK(target_minor > 0),
  saved_minor INTEGER NOT NULL DEFAULT 0 CHECK(saved_minor >= 0),
  currency TEXT NOT NULL CHECK(currency IN ('UZS', 'USD', 'EUR')),
  deadline_iso TEXT,
  image_ref TEXT,
  is_featured INTEGER NOT NULL DEFAULT 0 CHECK(is_featured IN (0, 1)),
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL
);

CREATE INDEX idx_goals_featured_updated
ON goals (is_featured DESC, updated_at_ms DESC);
```

### Schema Version 2 (`transactions` Ledger — Stage 03)

```sql
CREATE TABLE IF NOT EXISTS transactions (
  id TEXT PRIMARY KEY NOT NULL,
  goal_id TEXT NOT NULL REFERENCES goals(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK(kind IN ('deposit', 'withdrawal')),
  amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
  currency TEXT NOT NULL CHECK(currency IN ('UZS', 'USD', 'EUR')),
  note TEXT,
  created_at_ms INTEGER NOT NULL,
  reversed_transaction_id TEXT REFERENCES transactions(id),
  idempotency_key TEXT UNIQUE
);

CREATE INDEX IF NOT EXISTS idx_transactions_goal_created
  ON transactions (goal_id, created_at_ms DESC);

CREATE UNIQUE INDEX IF NOT EXISTS idx_transactions_unique_reversal
  ON transactions (reversed_transaction_id)
  WHERE reversed_transaction_id IS NOT NULL;
```

### Schema Version 3 (Cross-Currency Audit Columns & `exchange_rates` Cache — Stage 04)

Non-destructive `v2 -> v3` migration (`GoalsDatabase._migrateToSchemaV3`):

1. **Additive nullable columns on `transactions`** (checked via `PRAGMA table_info(transactions)` before `ALTER TABLE ADD COLUMN`; all existing Stage 03 same-currency rows retain `NULL` — historical rates are NEVER invented):
   - `original_amount_minor INTEGER`
   - `original_currency TEXT CHECK(original_currency IS NULL OR original_currency IN ('UZS', 'USD', 'EUR'))`
   - `rate_numerator INTEGER`
   - `rate_denominator INTEGER`
   - `rate_display TEXT`
   - `rate_provider TEXT`
   - `rate_effective_at_ms INTEGER`
   - `rate_retrieved_at_ms INTEGER`

2. **`exchange_rates` local cache table:**

```sql
CREATE TABLE IF NOT EXISTS exchange_rates (
  source_currency TEXT NOT NULL CHECK(source_currency IN ('UZS', 'USD', 'EUR')),
  target_currency TEXT NOT NULL CHECK(target_currency IN ('UZS', 'USD', 'EUR')),
  rate_numerator INTEGER NOT NULL CHECK(rate_numerator > 0),
  rate_denominator INTEGER NOT NULL CHECK(rate_denominator > 0),
  rate_display TEXT NOT NULL,
  provider_id TEXT NOT NULL,
  provider_label TEXT NOT NULL,
  is_test_fixture INTEGER NOT NULL DEFAULT 0 CHECK(is_test_fixture IN (0, 1)),
  effective_at_ms INTEGER NOT NULL,
  retrieved_at_ms INTEGER NOT NULL,
  PRIMARY KEY (source_currency, target_currency)
);
```

### Migration Guarantees
- `GoalsDatabase.schemaVersion` is currently `3`.
- Upgrades (`v1 -> v2`, `v2 -> v3`, and fresh `v1 -> v3`) run incrementally inside SQLite's upgrade transaction, preserving 100% of existing `goals` and `transactions` rows untouched.
- Downgrades (`onDowngrade`) are explicitly blocked with an `UnsupportedError` to prevent silent data loss.

---

## 4. Official Exchange-Rate Provider & Freshness Policy

- **Provider:** `CbuExchangeRateProvider` (`providerId = "cbu_uz"`, `providerLabel = "ЦБ РУз (cbu.uz)"`).
- **Endpoint:** `https://cbu.uz/en/arkhiv-kursov-valyut/json/` via `dart:io` `HttpClient` with an 8-second timeout for connection, response headers and inactivity between body chunks. A 1 MiB limit applies to the response while it streams, before UTF-8 decoding and JSON parsing. An oversized declared length is rejected immediately, and the streamed byte count is enforced even for chunked or decompressed bodies.
- **Concurrent refresh:** Calls to `refreshRates()` during an active refresh share the same fetch, SQLite write and completion result. Failure preserves the cached pairs, reports the localized error to the UI and returns `false` to all callers. A subsequent call can retry.
- **Parsing & Exact Rational Derivation:** Validates `USD` and `EUR` entries (`Nominal == "1"`, strict `DD.MM.YYYY` publication date) and hands raw decimal rate strings directly to Rust `buildCbuRatePairs`, deriving all 6 directed pairs (`USD->UZS`, `UZS->USD`, `EUR->UZS`, `UZS->EUR`, `EUR->USD`, `USD->EUR`) in reduced integer rational form.
- **Caching & Offline Resilience:** `SqliteExchangeRateCache` stores all pairs atomically via batch upsert. On startup, `ExchangeRateController.loadCached()` loads immediately from SQLite before kicking off a non-blocking `refreshRates()`. Any network/timeout/malformed-payload failure preserves existing cached rates untouched.
- **Freshness Policy (`RateFreshness`):**
  - `fresh`: retrieved `< 24 hours` ago.
  - `cached`: retrieved `24..72 hours` ago (usable for display & cross-currency with a clear cached indicator).
  - `stale`: retrieved `>= 72 hours` ago (usable for display with warning; requires explicit user confirmation before committing a cross-currency deposit).
  - `unavailable`: no rate available in cache or memory.

---

## 5. Historical Accounting Immutability & Cross-Currency Reversals

- **Display-Only Conversion:** Switching `ExchangeRateController.displayCurrencyOverride` converts goal summary metrics strictly for presentation via Rust `convertGoalDisplay`. It NEVER mutates a goal's accounting currency or persisted `saved_minor`.
- **Immutable Cross-Currency Deposits:** `recordCrossCurrencyDeposit` locks the confirmed `ExchangeRateSnapshot` inside a single SQLite transaction, computes `amount_minor = validated.convertedAmountMinor` via Rust `validateCrossCurrencyDeposit`, persists the converted amount in the goal's currency alongside all original/rate audit columns, replays the full chronological ledger via Rust, and atomically updates `goals.saved_minor`.
- **No Retroactive Revaluation:** Subsequent exchange-rate updates NEVER change historical transaction amounts or goal balances.
- **Exact Historical Reversals:** Reversing a cross-currency deposit appends a compensating `withdrawal` for the EXACT historical `amount_minor` recorded at commit time (via Rust `planTransactionReversal`), NEVER revalued at today's rate, while preserving audit metadata referencing the original transaction and its locked historical rate.

---

## 6. Managed Image Lifecycle

Implemented by `LocalGoalImageStore` under `<ApplicationSupportDirectory>/goal_images/`:
- Magic-byte validation (PNG, JPEG, WEBP, GIF), max 15 MB, atomic `.tmp -> rename`, path-traversal prevention, graceful `null` resolution for missing files, rollback on DB write failure, and reference-counted deletion only after DB commit.
