# NEXUS PIG — Local-First Data Architecture (Stages 02–06C.1)

## 1. Privacy & Local-First Guarantees

- **Local-First by Design:** All savings goals, auditable transaction ledger rows, cached exchange-rate pairs, and goal cover images live exclusively in app-private local storage on the user's device.
- **Minimal, Transparent Network Access (Stage 04):** The app makes outbound HTTPS requests solely to the official public Central Bank of Uzbekistan JSON endpoint (`https://cbu.uz/en/arkhiv-kursov-valyut/json/`) with zero API keys, zero analytics/telemetry, zero crash reporting, and zero cloud sync. Native balances and same-currency operations remain available offline. Cross-currency operations require a cached rate.
- **Zero Invented Contributions & Zero Invented Rates:** Every newly created goal starts with `saved_minor = 0`. Balance changes occur solely through validated ledger entries. If no cached rate exists for a pair, display conversion returns `null` rather than inventing or approximating a rate.
- **Single Source of Financial Truth (Rust FFI):** All goal-name validation, amount parsing, transaction validation, chronological ledger replay, reversal planning, CBU rational rate-pair construction, exact rational currency conversion (Half-Up rounding), display conversion, and cross-currency deposit and withdrawal validation execute in Rust (`nexus_pig_core`) via `SavingsCalculationEngine` (`RustSavingsEngine`). Dart never duplicates financial math or uses floating-point arithmetic on money or exchange rates.

---

## 2. SQLite Storage & Platform Initialization

- **Engine:** `sqflite` on Android/iOS; `sqflite_common_ffi` on Linux, Windows, macOS, and unit/integration tests (`GoalsDatabase.ensurePlatformFactoryInitialized()`).
- **Default Location:** `<ApplicationSupportDirectory>/nexus_pig_goals.db` (resolved via `path_provider`), or an explicit `customPath` for isolated tests.
- **Connection Pragmas:**
  - `PRAGMA foreign_keys = ON;` (cascades explicit goal deletion to ledger rows and plan revisions, and enforces reversal self-references)
  - `PRAGMA journal_mode = WAL;` (enabled on file-backed databases, gracefully skipped for `:memory:`).

---

## 3. Schema Evolution (`v1 -> v2 -> v3 -> v4 -> v5 -> v6 -> v7`)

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
- `GoalsDatabase.schemaVersion` is currently `6`.
- Upgrades run incrementally inside SQLite's upgrade transaction. The v4 migration creates `savings_plans` and preserves all existing goals, images, ledger rows and cached rates.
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
  - `stale`: retrieved `>= 72 hours` ago (usable for display with warning; requires explicit user confirmation before committing a cross-currency deposit or withdrawal).
  - `unavailable`: no rate available in cache or memory.

---

## 5. Historical Accounting Immutability & Cross-Currency Reversals

- **Display-Only Conversion:** Switching `ExchangeRateController.displayCurrencyOverride` converts goal summary metrics strictly for presentation via Rust `convertGoalDisplay`. It NEVER mutates a goal's accounting currency or persisted `saved_minor`.
- **Immutable Cross-Currency Deposits:** `recordCrossCurrencyDeposit` locks the confirmed `ExchangeRateSnapshot` inside a single SQLite transaction, computes `amount_minor = validated.convertedAmountMinor` via Rust `validateCrossCurrencyDeposit`, persists the converted amount in the goal's currency alongside all original/rate audit columns, replays the full chronological ledger via Rust, and atomically updates `goals.saved_minor`.
- **No Retroactive Revaluation:** Subsequent exchange-rate updates NEVER change historical transaction amounts or goal balances.
- **Cross-Currency Withdrawals (UX-05A):** `recordCrossCurrencyTransaction(kind: withdrawal)` uses the same transaction boundary and audit columns as deposits. Rust `validate_cross_currency_transaction` parses the amount in the requested currency, converts it once with the half-up rule to the goal's minor unit, rejects a positive amount that rounds to zero and rejects a deduction above the replayed balance. The row stores `kind = 'withdrawal'`, `amount_minor` (the accounting deduction), `original_amount_minor`, `original_currency` and the full rate snapshot. Same-currency withdrawals keep the original offline path. No schema change was needed: the v3 audit columns were never restricted to deposits, so UX-05A retained schema v4.
- **Exact Historical Reversals:** Reversing a cross-currency deposit appends a compensating `withdrawal` (and reversing a cross-currency withdrawal appends a compensating `deposit`) for the EXACT historical `amount_minor` recorded at commit time (via Rust `planTransactionReversal`), NEVER revalued at today's rate, while preserving audit metadata referencing the original transaction and its locked historical rate.

---

## 6. Managed Image Lifecycle

Implemented by `LocalGoalImageStore` under `<ApplicationSupportDirectory>/goal_images/`:
- Magic-byte validation (PNG, JPEG, WEBP, GIF), max 15 MB, atomic `.tmp -> rename`, path-traversal prevention, graceful `null` resolution for missing files, rollback on DB write failure, and reference-counted deletion only after DB commit.

### Web / iPhone PWA (Stage 10.1)

Implemented by `WebGoalImageStore` + `WebGoalImagePicker` (`lib/features/web/web_goal_image_store.dart`):
- **Picker.** A hidden `<input type="file" accept="image/*,.heic,.heif">` opened synchronously from the tap (iOS Safari requirement). On iPhone this offers Photo Library, Take Photo and Files; the `cancel` event resolves to "no change".
- **Processing before storage.** Size limit 40 MB, magic-byte sniffing (JPEG, PNG, WebP, GIF, HEIC/HEIF, AVIF), header dimension check (max 64 MP), browser decode via `<img>.decode()` (applies EXIF orientation; Safari also decodes HEIC), downscale to max 1280 px on the long side, re-encode to JPEG q0.85 (PNG kept for alpha-capable sources up to 1.5 MB). Failures raise `GoalImageImportException` with Russian messages and never touch the existing image.
- **IndexedDB v2.** `nexus_pig_db` version 2 adds a separate `goal_images` object store (keyPath `id`, records `{id, mime, width, height, byte_length, created_at_ms, data: ArrayBuffer}`). The upgrade only creates missing stores, so all v1 financial stores and the `localStorage` backup are untouched. `goal_images` is excluded from the clear-and-rewrite snapshot commits. ArrayBuffer (not Blob) is stored for consistent Safari behaviour. A tab holding the old schema now delays rather than fails the upgrade, and connections close on `versionchange`.
- **References.** `goals.image_ref = web-<32 hex>.<jpg|png|webp>`. Display uses a cached `blob:` URL per reference and decodes at most a 2×-slot-sized bitmap.
- **Consistency.** Same controller lifecycle as native: the new image is written first; if the goal write fails it is deleted; the old image is deleted only after the goal commit. Quota errors (`QuotaExceededError`) surface as a Russian message. A startup sweep removes images no goal references (e.g. a tab closed mid-save).
- **Backup.** Images are not part of JSON export v2 (`includes_goal_images: false`, per-goal `has_image`).

---

## 7. Savings Planner (Stage 05)

- **Calendar.** Rust's `engine/planner.rs` uses Gregorian civil dates and Dart passes calendar components as `YYYYMMDD`. The start date sets the daily, weekly or monthly anchor. Weekly dates keep that weekday. Monthly dates use the original day of the month, clamped independently to the last day of each shorter month. Today's date and the deadline are inclusive when scheduled. Missed dates are excluded from the updated recommendation. An unfinished goal with no opportunities has no feasible schedule under those settings.
- **Exact installments.** Rust divides the outstanding minor-unit balance by the number of opportunities. The first remainder-count dates use the rounded-up quotient, and the other dates use the lower quotient. For example, 100 units across three dates become 34, 33 and 33. If the amount is smaller than the number of dates, later dates require zero. The screen shows the precise split and the next amount. A completed or overfunded goal requires zero additional savings.
- **Saved revisions.** Schema v4 stores immutable revisions keyed by goal ID and revision number. Each revision contains a UUID, creation timestamp, local baseline date, starting balance and target in the native currency, the schedule rule version, start date, deadline, frequency, original regular amount, link to the goal deadline, and a stable ledger transaction ID marking the cutoff. Explicit edits append a revision. Explicit goal deadline updates and revision insertion share one SQLite transaction. Preview concurrency checks prevent applying an outdated balance, configuration or goal deadline. The goal foreign key cascades on deletion.
- **Original and updated calculations.** The accepted revision is the baseline for comparison. The updated recommendation uses the current balance, target, date and eligible schedule. An explicitly separate deadline stays with the plan. When a plan follows the goal's deadline, a later goal deadline edit applies to the recommendation. Removing that linked deadline leaves the original revision available and requires selecting a new date for the recommendation. If a zero-balance goal changes native currencies before any transaction, the old revision remains stored and the user can create a replacement in the new currency.
- **Real progress.** SQLite supplies signed post-baseline ledger rows by stable cutoff, including converted deposits, withdrawals and compensating entries in the original accounting currency. Rust compares cumulative actual savings with the accepted schedule. Today's planned amount is the end-of-day reference. A scheduled installment becomes overdue on the following calendar day. The graph samples long planned schedules, keeps actual daily balance changes, and uses distinct renderings and explicit labels for the two series.

## 8. History Studio (Stage 06A)

- **Queries and migration.** Schema v5 adds two ascending indices on the existing ledger, one by `created_at_ms` and one by `(goal_id, created_at_ms)`. Both can be scanned backwards for `ORDER BY created_at_ms DESC, rowid DESC`. The cursor carries both sort keys, and each page checks for one additional matching row. The migration changes no financial row or legacy index. A rollback to a schema-v4 build requires a pre-upgrade SQLite backup. The goal foreign key still cascades on explicit goal deletion, so the history does not retain entries for deleted goals.
- **Local calendar.** `created_at_ms` stores an instant in Unix milliseconds. History displays the instant in the device's local timezone and shows the exact UTC timestamp in the record details. Day filters use the half-open interval from local midnight of the first day to local midnight after the final day. The next boundary is constructed as a civil date, including across daylight-saving transitions. The last 7 and 30 days include today. This month starts on the first local day of the current month and ends today.
- **Search and filters.** Goal, ledger kind, reversal membership, date and cursor conditions run in SQLite with bound parameters. The search term is a literal substring of a note or current goal name, case-folded with Dart lowercase handling in bounded database batches. This includes Cyrillic without assuming SQLite's ASCII-only case folding is sufficient. Filters are combined with AND. A cancelled original retains its original kind, and the reversal filter includes originals and compensating entries. Filters and scroll position last for the in-memory session, including between app tabs. A new application session starts with the defaults.
- **Totals and chart.** Rust checks integer minor-unit sums and keeps UZS, USD and EUR separate. The count includes every matching row, including cancelled originals and compensating entries. Both rows of a reversal pair are excluded from deposits, withdrawals, net change and chart activity, even when only one row matches the filters. The all-time unfiltered net therefore agrees with the ledger replay for the currency. A filtered net describes active operations matching those filters. The optional single-currency chart displays up to six consecutive months ending at the latest matching activity, with zero activity shown for gaps and exact values available in accessible labels.
- **Details and reversal.** The details use the persisted original and accounting amounts and the immutable rate snapshot. A confirmed reversal delegates to the existing SQLite transaction and Rust reversal validation. Its idempotency key is stable per original transaction. The original row and its exact rate remain intact.

## 9. Settings Studio (Stage 06B)

- **Migration.** Schema v6 creates the local `app_settings` table and ensures the approved History indices exist. It accepts both the approved v5 layout and the earlier v5 prototype with preferences. The upgrade retains existing keys and never rewrites goals, the ledger, rate snapshots or plan revisions.
- **Settings lifecycle.** The app loads settings before the first frame. Confirmed writes update a single key and are serialized so a failed preference cannot roll back another one. Home and Settings use the same persisted display preference and the Stage 04 Rust conversion engine. The preference affects presentation on Home. If a conversion rate is missing, Home shows the accounting currency of the goal. Historical rows, amounts and plan baselines retain their recorded currencies.
- **Accessibility.** System reduced motion takes priority. The app preference can further restrict motion. Decorative animation and haptic preferences are independent. Haptic requests only run on Android and iOS if enabled.
- **Export.** The desktop save dialog is user-initiated. The JSON is built from a read transaction including local preferences and immutable historical metadata. See [Export format](EXPORT_FORMAT.md) for the schema and file handling.

## 10. Theme Studio (Stage 06B.1)

The `color_theme` row in `app_settings` stores one of `emerald`, `amethyst`, `crimson`, `ocean` or `monochrome`. The existing SQLite v6 key-value schema supports the setting without a migration. A missing or unrecognized value reads as Emerald. A selection previews immediately and is saved through the existing serialized settings queue. A failed write restores the last saved selection. JSON exports include the theme in `preferences`.

Flutter’s `ThemeData` and the `NexusColors` theme extension share the same semantic palette. Custom text styles and painters use that palette. The glyph and piggy-bank geometry stay the same, and chart values come from the existing Rust computation. Error and warning colors have fixed meanings across palettes. The theme transition lasts 220 ms when enabled and snaps immediately when system or app settings limit motion or disable decorative animations.

## 11. Goal Celebration and Future Me (Stage 06C)

- **Completion receipt.** Inside the SQLite write transaction, the ledger computes goal progress with Rust before and after appending the savings operation. The committed receipt qualifies only for an original deposit whose previous progress was incomplete and whose resulting balance is at least the target. This covers exact completion, overfunding and historical-rate conversions. Retries return the existing transaction ID as a duplicate, and reversals produce no completion receipt. Serialized writes allow one receipt per crossing. A withdrawal followed by a new deposit can yield a different qualifying transaction ID.
- **Presentation.** Savings Studio uses the committed transaction ID as the celebration route identifier. The route opens only from the save response and is never reconstructed from a goal's current balance. Dismissal and app restarts do not replay an event, including a commit immediately before app shutdown. The celebration uses the theme's accent and honors system and app motion preferences.
- **SQLite v7.** The additive migration creates `future_me_letters` in the normal SQLite upgrade transaction. Its primary key `goal_id` references `goals(id)` with cascading delete. The row keeps `body`, `created_at_ms`, `updated_at_ms`, and optional `revealed_at_ms`. Existing application tables and financial records are retained. Goal metadata and letter edits are written together. Goal edits leave the ledger-controlled `saved_minor` column alone.
- **Letter access.** Goal projections contain presence and reveal timestamps. Letter text is queried only by the explicit editor, reader or export. Editing and deletion of an existing letter are available while the goal is incomplete and the letter is unopened. An unopened letter can be revealed while funded and locks again if a withdrawal takes the balance below target. A deliberately revealed letter remains accessible, including after a withdrawal. The first reveal time is stored once in a transaction. When a completed goal has no letter, the user can write one and open it immediately after saving, with its actual creation date.
- **Export.** [JSON schema v2](EXPORT_FORMAT.md) includes the private letter text and its real timestamps. Both SQLite and the user-selected JSON file contain the text locally. The app does not encrypt the letter separately.

## 12. Smart Goal Lifecycle & Automatic Featured Rotation (Stage 06C.1)

- **No schema migration required (remains SQLite v7).** Completion is derived deterministically from the authoritative integer accounting balance in each goal's native currency (`saved_minor >= target_minor`). Exact 100% and overfunded (>100%) goals are completed; goals below 100% (including 99.99%) remain active. Display-currency overrides and exchange rates never determine completion.
- **Non-destructive completion.** Completed goals are never deleted and retain all ledger entries, savings plan revisions, managed cover images, and Future Me letters. They are presented under **Goals → Completed** (`Выполнено`) with full access to History (filtered by goal), Withdrawal/Correction, Savings Planner, Future Me (without replaying celebration), Edit, and Delete.
- **Deterministic featured-goal ranking (`GoalLifecycle`).** Only active (`saved_minor < target_minor`) goals are eligible to be featured on Home. When automatic selection or fallback runs (after featured completion, deletion, target edit completing the featured goal, or startup reconciliation of a stale persisted `is_featured` flag), active goals are ranked deterministically with zero floating-point math:
  1. Highest exact completion ratio `saved_minor / target_minor`, compared via overflow-safe `BigInt` cross-multiplication (`a.savedMinor * b.targetMinor` vs `b.savedMinor * a.targetMinor`).
  2. Earliest valid upcoming deadline (`deadline != null && deadline >= today`). Goals without deadlines remain fully eligible.
  3. Earlier `created_at_ms`.
  4. Stable lexicographical `id`.
- **Manual selection preservation & celebration sequencing.** A user's manually pinned active featured goal is preserved even when another active goal has a higher completion ratio. When a deposit completes the currently featured goal in the UI, `GoalsController` holds the completed goal on Home until `GoalCelebration` (and any optional Future Me reveal) is dismissed, then atomically reconciles `is_featured` in SQLite and scrolls Home smoothly to the next active goal (or to the All-Goals-Completed state when no unfinished goals remain).
- **Reactivation without focus theft.** If a withdrawal, reversal, or target increase drops a completed goal below 100%, it returns to Active while preserving all history and revealed Future Me letters. It does not steal Home focus from an already-valid active featured goal, can be manually pinned again, and is only promoted automatically if Home previously had no active featured goal.



## Currency expansion (v1.1)

- **Accounting.** UZS has zero fractional digits. USD, EUR, RUB and BYN have two. Native conversion uses Rust integer minor units and rational rates. The browser matches the same calculations with Dart `BigInt`. Half-up rounding is applied once, when converting to target minor units.
- **Official CBU quotes.** Each currency's rate is divided by its positive `Nominal` before composing directed pairs through UZS. A direct pair keeps the quote's official date. A cross-rate takes the earlier of its two dates. A missing optional RUB or BYN quote creates no new pairs for that currency. Cached pairs survive partial updates. The existing retrieval-age and stale confirmation rules still apply. The fixed-purpose Netlify proxy forwards no app data.
- **Preferences.** `visible_currencies` stores enabled codes in the order UZS, USD, EUR, RUB, BYN. Older profiles start with all five enabled and keep any saved display preference. When a chosen primary is disabled, the first enabled currency in that order becomes primary. The existing per-goal display mode remains available. Both fields save atomically when they change together. Accounting currencies remain available for operations on existing goals, even when hidden.
- **SQLite v8.** The migration broadens currency constraints in goals, transactions (including original currency), plans and cached rates. All values, rowids, indexes and references are copied inside the upgrade transaction. The migration checks foreign keys before commit. The settings table remains key/value.
- **IndexedDB v2.** Store names and schema stay the same. The supported codes and preferences are additive. Existing records and managed goal images require no rewrite to use the new currency settings.
