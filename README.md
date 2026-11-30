# NEXUS PIG

**Save smarter. Dream bigger.**

Локальный персональный трекер накоплений на базе **Flutter** и **Rust** (`flutter_rust_bridge`).

> **Текущий этап:** `Stage 04 — Multi-Currency Studio`
> Мультивалютный трекер накоплений: официальные курсы ЦБ РУз (`cbu.uz`) без секретных ключей, точная рациональная конвертация в Rust (без `f32`/`f64`), переключение валюты отображения (`UZS`/`USD`/`EUR`), кросс-валютные пополнения с фиксацией исторического курса в SQLite v3, локальный кэш курсов для оффлайн-работы и исправленная единая маска заливки копилки (включая ухо и хвостик на 100%). NEXUS PIG — виртуальный трекер и не переводит реальные деньги.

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

Сценарий Stage 04 проверяет цель на 17 000 000 UZS. При тестовом курсе 12 017,70 UZS за 1 USD взнос 50,00 USD даёт ровно 600 885 UZS. После перезапуска SQLite и обновления курса сумма остаётся прежней, а отмена списывает ровно 600 885 UZS. Тесты и снимки используют фиксированные курсы.

Снимки Stage 04 находятся в [docs/screenshots/stage04_final](docs/screenshots/stage04_final). Проверка снимков из корня проекта:

```bash
flutter test --dart-define=SCREENSHOT_STAGE=stage04_final tool/capture_mobile_screenshots_test.dart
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
- [x] **Stage 03** — Savings Studio: пополнения, снятия, append-only журнал операций (SQLite v2), интерактивная копилка (утверждён)
- [x] **Stage 04** — Multi-Currency Studio: официальные курсы ЦБ РУз (`cbu.uz`), рациональная конвертация в Rust, кросс-валютные пополнения (SQLite v3), единый силуэт копилки (ожидает утверждения владельцем)
- [ ] **Stage 05** — Планирование накоплений
- [ ] **Stage 06** — История и настройки
- [ ] **Stage 07** — Финальная интеграция и подготовка релиза
