# NEXUS PIG — Local-First Data Architecture (Stage 02)

## 1. Privacy & Local-First Guarantees

- **100% Offline & Local-Only:** All savings goals, settings, and goal cover images live exclusively in app-private local storage on the user's device.
- **Zero Network & Zero Telemetry:** No HTTP clients, no analytics SDKs, no remote crash reporters, and no cloud sync.
- **Zero Invented Contributions:** Every newly created goal in Stage 02 is persisted with `saved_minor = 0`. Demo preview data is strictly ephemeral in-memory UI state and is automatically disabled the moment any real goal exists.
- **Single Source of Financial Truth (Rust FFI):** All goal-name validation, target-amount parsing, single-goal progress calculations, and same-currency portfolio summaries execute in Rust (`nexus_pig_core`) via `SavingsCalculationEngine` (`RustSavingsEngine`). Dart never duplicates monetary parsing or financial math, and currencies (`UZS`, `USD`, `EUR`) are never mixed or converted.

---

## 2. SQLite Storage & Platform Initialization

- **Engine:** `sqflite` on Android/iOS; `sqflite_common_ffi` on Linux, Windows, macOS, and unit/integration tests (`GoalsDatabase.ensurePlatformFactoryInitialized()`).
- **Default Location:** `<ApplicationSupportDirectory>/nexus_pig_goals.db` (resolved via `path_provider`), or an explicit `customPath` for isolated tests.
- **Connection Pragmas:**
  - `PRAGMA foreign_keys = ON;`
  - `PRAGMA journal_mode = WAL;` (enabled on file-backed databases, gracefully skipped for `:memory:`).

---

## 3. Schema Version 1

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
- `id`: RFC 4122 UUID v4 generated locally via `Random.secure()`.
- `target_minor` / `saved_minor`: Exact 64-bit integer minor units (`so'm` for `UZS`, cents for `USD`/`EUR`). Floating-point types are never stored.
- `currency`: Uppercase ISO-4217 code constrained to `UZS`, `USD`, or `EUR`.
- `deadline_iso`: Optional date-only ISO-8601 string (`YYYY-MM-DD`, normalized to UTC midnight).
- `image_ref`: Optional app-managed filename (`<uuid>.<ext>`) with no directory separators, resolved strictly inside `<baseDir>/goal_images/`.
- `is_featured`: Boolean integer (`0` or `1`). `SqliteGoalsRepository` enforces the **single-featured-goal invariant** inside SQLite transactions:
  - Creating the first goal (or a goal with `isFeatured = true`) ensures it is the sole featured goal.
  - Updating a goal preserves exactly one featured goal.
  - Deleting the featured goal automatically promotes the most recently updated remaining goal.
  - Query ordering is deterministic: `is_featured DESC, updated_at_ms DESC, created_at_ms DESC`.

---

## 4. Schema Migration Strategy

- `GoalsDatabase.schemaVersion` is currently `1`.
- **Upgrades (`onUpgrade`):** Dispatched incrementally (`oldVersion + 1 .. newVersion`) inside SQLite's upgrade transaction. Every future stage (e.g., Stage 03 `contributions` ledger table with foreign key `goal_id REFERENCES goals(id) ON DELETE CASCADE`) MUST use additive `CREATE TABLE` / `ALTER TABLE` or non-destructive table-copy migrations. Existing `goals` rows are **never dropped or truncated**.
- **Downgrades (`onDowngrade`):** Explicitly blocked with an `UnsupportedError` rather than silently wiping or recreating the database.

---

## 5. Managed Image Lifecycle

Implemented by `LocalGoalImageStore` under `<ApplicationSupportDirectory>/goal_images/`:

1. **Pre-Import Validation:**
   - Verifies source file exists, is non-empty (`> 0` bytes), and is at most **15 MB** (`15 * 1024 * 1024` bytes).
   - Inspects leading magic bytes (not file extensions):
     - **PNG:** `89 50 4E 47 0D 0A 1A 0A`
     - **JPEG:** `FF D8 FF`
     - **WEBP:** `RIFF....WEBP`
     - **GIF:** `GIF87a` / `GIF89a`
   - Rejects corrupted, empty, oversized, or non-image files with a clean Russian `GoalImageImportException`.
2. **Atomic Copy:**
   - Streams bytes to `<uuid>.<ext>.tmp`, flushes, and atomically renames to `<uuid>.<ext>`.
   - Any failure cleans up `.tmp` automatically so partial files are never left behind.
   - Because the app owns its managed copy, the goal image remains intact even if the user later moves or deletes the original source file.
3. **Path-Traversal Protection & Graceful Missing-File Handling:**
   - `resolveReadableFile` and `deleteManagedImage` reject any reference containing `/`, `\`, `..`, or mismatching `p.basename(ref)`, and verify the resolved path stays strictly inside `goal_images/`.
   - Missing or zero-byte files resolve to `null` instead of crashing the UI.
4. **Reference-Safe Deletion & Rollback (`GoalsController`):**
   - **Create:** Imports image first -> inserts DB row -> if DB insert fails, deletes newly imported managed copy.
   - **Update (replace/remove):** Imports new image first -> updates DB row -> if DB update fails, deletes newly imported copy -> **only after DB commit succeeds**, checks `countImageReferences(oldRef)` and deletes `oldRef` iff `== 0`.
   - **Delete:** Deletes DB row first -> checks `countImageReferences(oldRef)` -> deletes `oldRef` iff `== 0`.
