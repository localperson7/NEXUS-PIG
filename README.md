# NEXUS PIG

**Save smarter. Dream bigger.**

Локальный персональный трекер накоплений на базе **Flutter** и **Rust** (`flutter_rust_bridge`).

> **Текущий этап:** `Stage 03 — Savings Studio`
> Полноценный локальный учёт накоплений: пополнения, снятия, append-only журнал операций в SQLite (v2) с безопасными корректирующими отменами, интерактивная анимированная копилка и все финансовые расчёты на Rust. NEXUS PIG — виртуальный трекер накоплений и не переводит реальные деньги.

---

## Архитектура

```text
NEXUS-PIG/
├── lib/
│   ├── app/                  # Точка сборки приложения (NexusPigApp)
│   ├── core/
│   │   ├── formatting/       # Целочисленное форматирование валют и процентов
│   │   ├── motion/           # Система анимаций с поддержкой reduced motion
│   │   └── theme/            # Дизайн-система (цвета, отступы, типографика, ThemeData)
│   ├── features/
│   │   └── home/             # Вертикальный срез Stage 01 (domain / data / presentation)
│   ├── src/rust/             # Автосгенерированные FFI-привязки flutter_rust_bridge
│   └── main.dart
├── rust/
│   ├── Cargo.toml            # Крейт nexus_pig_core (cdylib / staticlib / rlib)
│   └── src/
│       ├── api/              # FFI-контракт (savings.rs)
│       ├── engine/           # Детерминированный целочисленный расчёт (currency, money, progress)
│       ├── frb_generated.rs  # Автосгенерированный мост flutter_rust_bridge
│       └── lib.rs
├── rust_builder/             # Интеграция Cargokit для Android / iOS / Linux
├── assets/branding/          # Векторный логотип N-копилки (nexus_pig_logo.svg)
├── docs/screenshots/         # Скриншоты реального приложения
├── test/                     # Unit-, widget-, responsive- и реальные FFI-тесты
├── flutter_rust_bridge.yaml
└── pubspec.yaml
```

### Финансовое ядро (`rust/`)
- Все денежные значения хранятся в целочисленных минорных единицах (`i64`) с расширенной промежуточной арифметикой (`i128` / `u128`) — **без чисел с плавающей точкой** для балансов и остатков.
- Поддерживаемые идентификаторы валют: `UZS` (0 знаков после запятой), `USD` (2 знака), `EUR` (2 знака).
- Расчёт остатка, перевыполнения (overfunded), неклиппированного и ограниченного `0–100%` прогресса в базисных пунктах (`10_000 bps = 100%`).

---

## Команды запуска и проверки (CachyOS Linux)

### 1. Проверка и тесты Rust-ядра
```bash
cd /home/abdu/Projects/NEXUS-PIG/rust
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test
```

### 2. Проверка, анализ и тесты Flutter (включая реальный FFI-тест)
```bash
cd /home/abdu/Projects/NEXUS-PIG
cargo build --manifest-path rust/Cargo.toml
flutter analyze
flutter test
```

### 3. Сборка и запуск Linux Desktop-версии
```bash
cd /home/abdu/Projects/NEXUS-PIG
flutter run -d linux
```

Или сборка и прямой запуск бинарного файла:
```bash
cd /home/abdu/Projects/NEXUS-PIG
flutter build linux --debug
./build/linux/x64/debug/bundle/nexus_pig
```

### 4. Повторная генерация FFI-привязок (после изменений в `rust/src/api/`)
```bash
cd /home/abdu/Projects/NEXUS-PIG
flutter_rust_bridge_codegen generate
```

---

## Статус этапов

- [x] **Stage 01** — Foundation, Rust core, `flutter_rust_bridge`, Design/Motion system, Premium Home Screen (утверждён)
- [x] **Stage 02** — Goal Studio: создание, редактирование, локальное хранение (SQLite) и управление целями (утверждён)
- [x] **Stage 03** — Savings Studio: пополнения, снятия, append-only журнал операций (SQLite v2), интерактивная копилка (ожидает утверждения владельцем)
- [ ] **Stage 04** — Конвертация валют
- [ ] **Stage 05** — Планирование накоплений
- [ ] **Stage 06** — История и настройки
- [ ] **Stage 07** — Финальная интеграция и подготовка релиза
