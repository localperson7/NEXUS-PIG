# Настройка релизной подписи Android (NEXUS PIG)

Gradle автоматически читает `android/key.properties`, если файл существует. Без него release-сборка получает debug-подпись. Такой APK предназначен для внутреннего тестирования. В GitHub Actions имя файла содержит `android-internal-test`.

Все ключи, пароли и файлы `key.properties` / `*.jks` / `*.keystore` должны храниться **строго вне Git** (они уже добавлены в `.gitignore`).

## 1. Создание приватного keystore (один раз у владельца)

```bash
keytool -genkeypair -v \
  -keystore ~/nexus-pig-upload-key.jks \
  -alias nexus-pig-upload \
  -keyalg RSA -keysize 4096 -validity 10000
```

Сохраните резервную копию `nexus-pig-upload-key.jks` и пароли в надёжном менеджере паролей.

## 2. Локальный файл `android/key.properties` (не коммитить)

```properties
storePassword=<пароль_хранилища>
keyPassword=<пароль_ключа>
keyAlias=nexus-pig-upload
storeFile=/home/<user>/nexus-pig-upload-key.jks
```

## 3. Сборка и проверка подписи перед публикацией

В `android/app/build.gradle.kts` уже настроен выбор подписи. При наличии `key.properties` Gradle создаёт конфигурацию `release` из четырёх указанных полей и выбирает её для сборки. Используйте абсолютный путь к файлу хранилища. Отсутствие файла свойств включает debug-подпись. Если файл есть, но параметры или ключ неверны, сборка завершится ошибкой.

Для Google Play соберите App Bundle. Для распространения вне магазина соберите APK и сверьте SHA-256 сертификата с ожидаемым сертификатом владельца:

```bash
flutter build appbundle --release
flutter build apk --release
apksigner verify --verbose --print-certs build/app/outputs/flutter-apk/app-release.apk
```
