# NEXUS PIG

**Save smarter. Dream bigger.**

Локальный персональный трекер накоплений на базе **Flutter** и **Rust** (`flutter_rust_bridge`) с поддержкой целочисленной финансовой арифметики (`i64` / `BigInt`), мультивалютных операций (`UZS`, `USD`, `EUR`), планировщика накоплений, истории операций, тем оформления, поздравлений и «Письма себе в будущее».

---

## Скриншоты

| Главный экран | Авторотация целей | Активные цели | Выполненные цели |
| :---: | :---: | :---: | :---: |
| ![Главная](docs/screenshots/stage06c1_final/01_home_featured_99pct_390x844.png) | ![Авторотация](docs/screenshots/stage06c1_final/04_home_after_rotation_iphone_78pct_390x844.png) | ![Активные](docs/screenshots/stage06c1_final/05_goals_active_tab_390x844.png) | ![Выполненные](docs/screenshots/stage06c1_final/06_goals_completed_tab_390x844.png) |

---

## Каналы распространения

1. **Android (`.apk`)** — нативная сборка с Rust FFI-библиотеками (`arm64-v8a`, `armeabi-v7a`, `x86_64`).
   > При настроенном `android/key.properties` Gradle использует закрытый ключ владельца. Без этого файла APK имеет debug-подпись. В GitHub Actions имя такого файла содержит `android-internal-test`. [Настройка подписи](docs/ANDROID_RELEASE_SIGNING.md).
2. **Linux (`.AppImage`)** — переносимый пакет `NEXUS-PIG-1.0.0-linux-x86_64.AppImage`, собираемый скриптом `packaging/linux/build_appimage.sh`.
   - Запуск: `chmod +x NEXUS-PIG-1.0.0-linux-x86_64.AppImage && ./NEXUS-PIG-1.0.0-linux-x86_64.AppImage`
3. **Windows (`.exe` / `.zip`)** — нативный Windows runner в `windows/`, установщик Inno Setup (`packaging/windows/nexus_pig.iss`) и автоматическая сборка в GitHub Actions (`windows-latest`).
4. **iPhone / iOS (PWA через Netlify)** — веб-приложение `build/web` с `netlify.toml`, iOS meta-тегами и `manifest.json` (`standalone`).
   - Установка на iPhone: открыть сайт в Safari → **Поделиться** → **На экран «Домой»**.
   - [Превью Stage 10.1](https://nexus-pig-stage10-preview.netlify.app) и [действующая версия Stage 09](https://nexus-pig.netlify.app) используют разные хранилища браузера. Автоматическая миграция происходит при обновлении на том же адресе.

---

## Архитектура и приватность

- **Local-first и приватность:** приложение не использует облачную синхронизацию, серверные аккаунты или телеметрию. Нативные платформы хранят данные в SQLite v7. Web/iPhone PWA начиная со Stage 10.1 использует браузерную БД `nexus_pig_db` (IndexedDB v2). При обновлении существующие записи автоматически переносятся из `localStorage` (`nexus_pig_store_v1`). Исходная запись остаётся в браузере как копия на момент обновления.
- **Целочисленная финансовая математика:**
  - Native (Linux / Android / Windows): финансовое ядро на Rust (`rust/src/engine/`) с хранением в минорных единицах (`i64`) и промежуточными вычислениями в `i128` / `u128`.
  - Web / iPhone PWA: паритетный движок `WebSavingsEngine` на чистом Dart `BigInt` (`lib/features/web/web_savings_engine.dart`) без `double`-арифметики для денег.
- **Поддерживаемые валюты:** `UZS` (0 знаков после запятой), `USD` (2 знака), `EUR` (2 знака).
- **Планировщик и курсы на Web:** Savings Planner поддерживает планы накоплений в браузере. Курсы ЦБ РУз запрашиваются через Netlify Function по адресу `/api/cbu-rates`. Исторические операции сохраняют использованный при записи курс.
- **Экспорт данных:** JSON `nexus-pig-export` v2 сохраняет денежные значения десятичными строками. Для фотографий целей файл содержит только отметку об их наличии. Импорт и восстановление данных пока недоступны. [Описание формата](docs/EXPORT_FORMAT.md).

---

## Структура проекта

```text
NEXUS-PIG/
├── lib/
│   ├── app/                  # Точка входа, bootstrap_native / bootstrap_web, NexusPigApp
│   ├── core/                 # Форматирование, анимации, платформенные адаптеры, дизайн-система
│   ├── features/             # Главная, цели, операции, курсы валют, история, планировщик, настройки, web
│   └── src/rust/             # Автосгенерированные FFI-привязки flutter_rust_bridge
├── rust/                     # Rust-ядро nexus_pig_core
├── android/                  # Android-раннер + Cargokit
├── linux/                    # Linux desktop-раннер
├── windows/                  # Windows desktop-раннер
├── web/                      # PWA-оболочка (index.html, manifest.json, иконки)
├── packaging/                # Скрипты упаковки Linux AppImage и Windows Inno Setup
├── .github/workflows/        # CI (ci.yml) и multi-platform релиз (release.yml)
├── netlify.toml              # Конфигурация публикации build/web на Netlify
└── test/                     # Unit-, widget-, FFI- и web-паритетные тесты
```

---

## Команды сборки и проверки (CachyOS Linux)

### Проверка Rust и Flutter
```bash
cd /home/abdu/Projects/NEXUS-PIG/rust
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test

cd /home/abdu/Projects/NEXUS-PIG
flutter analyze
flutter test --reporter compact
```

### Локальные сборки
```bash
# Linux AppImage
flutter build linux --release
./packaging/linux/build_appimage.sh 1.0.0

# Android APK (внутренний тест, если android/key.properties не задан)
flutter build apk --release

# Web / iPhone PWA
flutter build web --release --no-wasm-dry-run
```

Браузерные тесты фото целей (Stage 10.1):

```bash
# Dart-тесты в настоящем Chrome (декодирование, EXIF, сжатие, IndexedDB v1→v2)
CHROME_EXECUTABLE=$(command -v google-chrome-stable) flutter test --platform chrome test/browser

# Playwright E2E по release-сборке (выбор/отмена/замена/удаление, перезапуск, квота, темы)
(cd build/web && python3 -m http.server 8791 --bind 127.0.0.1) &
NODE_PATH=<каталог с playwright> node tool/web_e2e/goal_images_e2e.cjs http://127.0.0.1:8791 /tmp/nexus-e2e
```

Тест Netlify-функции курсов ЦБ РУз (`/api/cbu-rates`):

```bash
node --test netlify/tests/
```

Тест лежит вне `netlify/functions/`: Netlify упаковывает каждый файл этой папки как функцию и отклоняет деплой с именем `cbu-rates.test` (HTTP 422).

### Деплой Web-превью (Netlify CLI)
```bash
# Только превью-сайт nexus-pig-stage10-preview; production nexus-pig этой командой не затрагивается
npx netlify deploy --prod --no-build \
  --site 86740fee-bd96-4b03-a742-aba8e34071d0 \
  --dir build/web --functions netlify/functions
```

Без `--functions netlify/functions` (например, при drag-and-drop) маршрут `/api/cbu-rates` пропадёт.

---

## Известные ограничения

- **Android подпись:** без приватного `android/key.properties` и keystore релизный APK подписывается debug-ключом и предназначен только для внутреннего тестирования, а не для публичного релиза.
- **Windows:** конфигурация и workflow (`windows-latest`) подготовлены и проверяются через GitHub Actions; локально на Linux бинарник `.exe` не запускался.
- **Фото целей на Web / iPhone PWA (Stage 10.1):** хранятся в IndexedDB (`goal_images`, БД v2) после сжатия до 1280 px. HEIC открывается в Safari; в браузерах без поддержки HEIC показывается подсказка. В JSON-экспорт фото не входят.
- **Бейдж «Powered by Netlify»:** Netlify внедряет его на стороне сервера, а не из кода проекта. На превью `nexus-pig-stage10-preview` он отключён штатной настройкой проекта (`built_with_badge_enabled=false`, Project configuration → General → Powered by Netlify badge), и нижняя навигация больше не перекрывается. Настройка действует для каждого сайта отдельно: на production `nexus-pig` бейдж включён, пока его не выключат там же. CSS/JS-обходы для скрытия не используются.
- **Хранилище PWA:** пользователь, браузер или ОС могут очистить данные сайта, включая финансовые записи, письма и фото. JSON-экспорт хранится отдельно и не включает изображения. Для холодного запуска PWA требуется сеть.

---

## Лицензия

Лицензия программного обеспечения для репозитория ещё не выбрана владельцем проекта (все права сохраняются за автором до явного добавления файла `LICENSE`).
