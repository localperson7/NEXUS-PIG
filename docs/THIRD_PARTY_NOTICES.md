# Сторонние компоненты NEXUS PIG

Лицензия MIT в корне репозитория распространяется на собственный код NEXUS PIG. Сторонние компоненты и их уведомления приведены ниже. Архив `THIRD-PARTY-LICENSES-AND-APPIMAGE-SOURCE.zip` в выпуске содержит тексты лицензий и исходники среды выполнения AppImage.

## Шрифты и графика

| Компонент | Условия и источник |
| --- | --- |
| Noto Sans 2.015 | SIL Open Font License 1.1. Copyright 2022 The Noto Project Authors. [Текст лицензии](licenses/NotoSans-OFL.txt) · [Исходный выпуск](https://github.com/notofonts/latin-greek-cyrillic/releases/tag/NotoSans-v2.015) |
| JetBrains Mono NL 2.304, Nerd Fonts 3.5.1 | SIL Open Font License 1.1. Copyright 2020 The JetBrains Mono NL Project Authors. Nerd Fonts добавляет глифы сторонних проектов. [Текст лицензии](licenses/JetBrainsMono-OFL.txt) · [Авторы, источники и лицензии глифов](licenses/JetBrainsMono-Nerd-Fonts-README.md) · [Исходный выпуск](https://github.com/ryanoasis/nerd-fonts/releases/tag/v3.5.1) |
| Material Icons | Apache License 2.0. Copyright Google LLC. Шрифт поставляется с Flutter. [Исходник и лицензия](https://github.com/google/material-design-icons) |

Изображения экранов показывают NEXUS PIG с демонстрационными данными. Названия и товарные знаки сторонних продуктов принадлежат их владельцам.

## Библиотеки и инструменты

- Flutter, Dart, плагины и компоненты движка сопровождаются уведомлениями `NOTICES.Z` в каталоге `flutter_assets`. Версии пакетов и источники зафиксированы в [pubspec.lock](../pubspec.lock). [Лицензия Flutter](https://github.com/flutter/flutter/blob/3.50.1/LICENSE)
- Зависимости Rust и их версии зафиксированы в [Cargo.lock](../rust/Cargo.lock). Архив выпуска включает тексты лицензий crate-зависимостей. Лицензия Cargokit сохранена в репозитории. [Лицензия Cargokit](../rust_builder/cargokit/LICENSE)
- SQLite распространяется как public domain. Пакет Dart `sqlite3` сохраняет собственную лицензию. [SQLite](https://sqlite.org/copyright.html)
- Установщик Windows создан с Inno Setup, © Jordan Russell и Martijn Laan. [Лицензия Inno Setup](https://github.com/jrsoftware/issrc/blob/main/license.txt)
- Обе сборки Windows содержат неизменённые файлы Microsoft Visual C++ v14 Runtime 14.52.37029 для x64. Используя включённую среду выполнения, вы принимаете условия Microsoft для неё. Если вы не принимаете условия, не используйте включённую среду выполнения. [Условия Microsoft](https://visualstudio.microsoft.com/license-terms/vs2026-ga-visualcpp-v14-redist-runtime/) · [Список распространяемых компонентов](https://learn.microsoft.com/en-us/visualstudio/releases/2026/redistribution)

## Среда выполнения AppImage

В AppImage включена среда AppImage Type 2 Runtime из коммита `fedfad51acc2860b2916a1eef32ba4a500ff31ef` (MIT), статически связанная с libfuse 3.15.0 (LGPL) и другими библиотеками. Архив выпуска содержит соответствующий исходный код среды, libfuse, патч среды для libfuse, инструкции сборки и лицензии. [Исходники и патч](https://github.com/AppImage/type2-runtime/tree/fedfad51acc2860b2916a1eef32ba4a500ff31ef) · [Сборка Runtime](https://github.com/AppImage/type2-runtime/actions/runs/39320578745)
