# NEXUS PIG — Local-First Data Architecture (Stage 02 & Stage 03)

## 1. Privacy & Local-First Guarantees

- **100% Offline & Local-Only:** All savings goals, auditable transaction ledger rows, and goal cover images live exclusively in app-private local storage on the user's device.
- **Zero Network & Zero Telemetry:** No HTTP clients, no analytics SDKs, no remote crash reporters, and no cloud sync.
- **Zero Invented Contributions:** Every newly created goal starts with `saved_minor = 0`. Balance changes occur solely through validated ledger entries. Demo preview data is strictly ephemeral in-memory UI state and is automatically disabled the moment any real goal exists.
- **Single Source of Financial Truth (Rust FFI):** All goal-name validation, amount parsing, transaction validation, chronological ledger replay, reversal planning, single-goal progress calculations, and same-currency portfolio summaries execute in Rust (`nexus_pig_core`) via `SavingsCalculationEngine` (`RustSavingsEngine`). Dart never duplicates monetary parsing or financial math, and currencies (`UZS`, `USD`, `EUR`) are never mixed or converted.

---

## 2. SQLite Storage & Platform Initialization

- **Engine:** `sqflite` on Android/iOS; `sqflite_common_ffi` on Linux, Windows, macOS, and unit/integration tests (`GoalsDatabase.ensurePlatformFactoryInitialized()`).
- **Default Location:** `<ApplicationSupportDirectory>/nexus_pig_goals.db` (resolved via `path_provider`), or an explicit `customPath` for isolated tests.
- **Connection Pragmas:**
  - `PRAGMA foreign_keys = ON;` (enforces `ON DELETE CASCADE` from `goals` to `transactions` and reversal self-references)
  - `PRAGMA journal_mode = WAL;` (enabled on file-backed databases, gracefully skipped for `:memory:`).

---

## 3. Schema Version 1 (`goals` — Stage 02)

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

### Column Invariants
- `id`: RFC 4122 UUID v4 generated locally via `Random.secure()` (`SavingsGoal.generateId()`).
- `target_minor` / `saved_minor`: Exact 64-bit integer minor units (`so'm` for `UZS`, cents for `USD`/`EUR`). Floating-point types are never stored.
- `saved_minor`: Cached projection of the goal's authoritative Rust ledger replay, updated atomically inside every transaction write and reconciled on startup (`reconcileGoalBalances`).
- `currency`: Uppercase ISO-4217 code constrained to `UZS`, `USD`, or `EUR`. Changing a goal's currency is blocked once the goal has any ledger entries.
- `deadline_iso`: Optional date-only ISO-8601 string (`YYYY-MM-DD`, normalized to UTC midnight).
- `image_ref`: Optional app-managed filename (`<uuid>.<ext>`) with no directory separators, resolved strictly inside `<baseDir>/goal_images/`.
- `is_featured`: Boolean integer (`0` or `1`). `SqliteGoalsRepository` enforces the **single-featured-goal invariant** inside SQLite transactions.

---

## 4. Schema Version 2 (`transactions` Ledger — Stage 03)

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

### Append-Only Ledger, Idempotency & Reversal Guarantees
- **Append-Only Auditability:** Individual `transactions` rows are never edited or deleted (except via `ON DELETE CASCADE` when the entire owning goal is deleted).
- **Atomic Commit & Rust Replay:** Every `recordTransaction` and `reverseTransaction` runs inside a single SQLite transaction:
  1. Checks `idempotency_key` first — if already committed, replays the ledger via Rust and returns `TransactionCommitResult(wasDuplicate: true)` with zero duplicate writes or balance double-counting.
  2. Replays the goal's chronological history (`ORDER BY created_at_ms ASC, rowid ASC`) via Rust `replayGoalLedger`.
  3. Validates the candidate operation (`validateTransaction`) or plans the compensating entry (`planTransactionReversal`) via Rust.
  4. Replays `[...existingEntries, newEntry]` via Rust `replayGoalLedger` as the final source-of-truth balance check.
  5. Inserts the new row into `transactions` and updates `goals.saved_minor` atomically.
- **Compensating Reversals:**
  - Reversing a `deposit` appends a `withdrawal` of the exact same `amount_minor` with `reversed_transaction_id = original.id` (blocked if remaining balance is insufficient).
  - Reversing a `withdrawal` appends a `deposit` of the exact same `amount_minor` with `reversed_transaction_id = original.id`.
  - Duplicate reversals are prevented both by Rust (`planTransactionReversal`) and by SQLite's partial unique index `idx_transactions_unique_reversal`.
  - Reversing a reversal is explicitly prohibited by Rust.
- **Startup Reconciliation:** `GoalsController.load()` calls `reconcileGoalBalances(engine)`, replaying each goal's ledger via Rust and syncing `goals.saved_minor` if the projection ever drifted, without discarding any data.

---

## 5. Schema Migration Strategy (`v1 -> v2` and Beyond)

- `GoalsDatabase.schemaVersion` is currently `2`.
- **Migration `v1 -> v2`:** Registered in `GoalsDatabase._migrations[2]` (`_createTransactionsSchemaV2`), creating `transactions`, `idx_transactions_goal_created`, and `idx_transactions_unique_reversal` with `IF NOT EXISTS`. Existing rows in `goals` (names, targets, currencies, deadlines, image references, featured flags) are **never dropped or mutated**.
- **Future Upgrades (`onUpgrade`):** Dispatched incrementally (`oldVersion + 1 .. newVersion`) inside SQLite's upgrade transaction using additive or non-destructive migrations only.
- **Downgrades (`onDowngrade`):** Explicitly blocked with an `UnsupportedError` rather than silently wiping or recreating the database.

---

## 6. Managed Image Lifecycle

Implemented by `LocalGoalImageStore` under `<ApplicationSupportDirectory>/goal_images/`:

1. **Pre-Import Validation:** Verifies file existence, size `> 0` and `<= 15 MB`, and true magic bytes (PNG, JPEG, WEBP, GIF).
2. **Atomic Copy:** Streams to `<uuid>.<ext>.tmp`, flushes, and renames to `<uuid>.<ext>`, cleaning up `.tmp` on error.
3. **Path-Traversal Protection & Missing-File Fallback:** Rejects path separators / `..` and resolves missing or zero-byte files to `null`.
4. **Reference-Safe Deletion & Rollback:** Rolls back newly imported images if a DB write fails, and deletes replaced/deleted images only after DB commit when `countImageReferences == 0`.
