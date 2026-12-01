# NEXUS PIG

**Save smarter. Dream bigger.**

Локальный персональный трекер накоплений на базе **Flutter** и **Rust** (`flutter_rust_bridge`).

> **Текущий этап — Stage 05, Savings Planner**
>
> Для каждой цели можно сохранить дневной, недельный или месячный план в её учётной валюте. Rust рассчитывает оставшиеся даты и взносы, а SQLite хранит версии плана и реальные операции. На экране видны исходный расчёт, обновлённая рекомендация и график фактических накоплений. Пользователь записывает собственные взносы в Savings Studio.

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
│   │   ├── home/             # Главный экран и финансовые показатели
│   │   └── planner/          # Состояние, SQLite и интерфейс планировщика
│   ├── src/rust/             # Автосгенерированные FFI-привязки flutter_rust_bridge
│   └── main.dart
├── rust/
│   ├── Cargo.toml            # Крейт nexus_pig_core (cdylib / staticlib / rlib)
│   └── src/
│       ├── api/              # FFI-контракты savings.rs и planner.rs
│       ├── engine/           # Денежные операции, календарь и планирование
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
- Даты взносов рассчитываются по календарю. В неделе используется день начала плана, а месячный график переносит 29–31-е число на последний день короткого месяца и возвращается к исходному числу в следующем подходящем месяце. Подробности округления, статусов и хранения приведены в [архитектуре данных](docs/DATA_ARCHITECTURE.md#7-savings-planner-stage-05).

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
flutter test tool/capture_mobile_screenshots_test.dart
```

Сквозной тест Stage 05 создаёт цель на 1 000 UZS и сохраняет недельный план на 250 UZS за взнос. После пополнения на 400 UZS рекомендация составляет 200 UZS. После снятия 100 UZS она составляет 234 UZS. Перезапуск сохраняет операции и исходную версию плана. [Финальные снимки Stage 05](docs/screenshots/stage05_final)

```bash
flutter test tool/capture_planner_screenshots_test.dart
```

**UX-05A.** Снять деньги можно в UZS, USD или EUR. Перед подтверждением видны введённая сумма, сумма списания в валюте цели, курс ЦБ, его источник и дата, а также остаток. Rust пересчитывает сумму один раз и отклоняет снятие больше накопленного. В журнале сохраняются исходная сумма и снимок курса, а отмена возвращает зафиксированную сумму. В Goal Studio убраны готовые примеры названий, а срок можно ввести вручную в формате `ДД.ММ.ГГГГ`, выбрать в календаре или кнопками «+3 мес», «+6 мес», «+1 год». [Снимки UX-05A](docs/screenshots/ux05a_final)

```bash
flutter test tool/capture_ux05a_screenshots_test.dart
```

**Stage 06A / 06B.** В «Истории» доступны поиск, фильтры, итоги по валютам и детали операций с сохранёнными курсами. В «Настройках» можно управлять оформлением и валютой отображения, обновлять курсы и сохранять JSON со своими записями. [Формат экспорта](docs/EXPORT_FORMAT.md) · [Снимки истории](docs/screenshots/stage06a_final) · [Снимки настроек](docs/screenshots/stage06b_final)

**Stage 06B.1.** Раздел «Настройки → Оформление → Цветовая тема» переключает Emerald, Amethyst, Crimson, Ocean и Monochrome. Выбор сохраняется локально. Контрольные снимки предыдущих этапов сохранены как исторические, а тесты интерфейса на текущей палитре сверяются с обновлёнными эталонами в подкаталоге `regression`. [Снимки Theme Studio](docs/screenshots/stage06b1_final)

**Stage 06C.** Когда пополнение поднимает баланс с уровня ниже цели до 100% или выше, копилка заполняется и открывается поздравление. В Goal Studio можно сохранить необязательное «Письмо себе в будущее». Оно открывается по действию пользователя, а после первого прочтения остаётся доступным. Выбор любой темы сразу закрывает меню. [Снимки и кадры анимации](docs/screenshots/stage06c_final)

```bash
flutter test tool/capture_stage06c_screenshots_test.dart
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
- [x] **Stage 04** — Multi-Currency Studio: официальные курсы ЦБ РУз, рациональная конвертация, кросс-валютные пополнения и единый силуэт копилки (утверждён)
- [x] **Stage 05** — Savings Planner: календарный график, версии плана и сравнение с фактическими накоплениями (ожидает приёмки владельцем)
- [x] **Stage 06A** — History Studio (утверждён)
- [x] **Stage 06B** — Settings Studio (утверждён)
- [x] **Stage 06B.1** — Theme Studio (утверждён)
- [x] **Stage 06C** — Goal Celebration и Future Me (ожидает приёмки владельцем)
- [ ] **Stage 07** — Финальная интеграция и подготовка релиза
