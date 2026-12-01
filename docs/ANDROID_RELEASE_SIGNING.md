# Настройка релизной подписи Android (NEXUS PIG)

Релизная сборка `android/app/build.gradle.kts` в текущей конфигурации использует `signingConfigs.getByName("debug")` для локальной проверки сборки. **Не публикуйте сборку с debug-подписью в Google Play.**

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

## 3. Подключение в `android/app/build.gradle.kts` перед публикацией

Перед загрузкой в Google Play замените `signingConfig = signingConfigs.getByName("debug")` на чтение `key.properties`, а затем соберите App Bundle:

```bash
flutter build appbundle --release
```
