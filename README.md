# Тир-лист шоколада Lenta v0.2.0 (Android APK + Windows EXE)

Репозиторий: `FidRay16/lenta-tierlist`

## Что нового в v0.2.0
- Убран ручной импорт JSON и удалён плагин `file_picker` (причина ошибки Android SDK 34/36).
- Добавлен встроенный мини-браузер (WebView на Android и WebView2 на Windows) для обновления цен прямо в открытой сессии `lenta.com`.
- Товары, временно пропавшие из наличия, **не удаляются** — они помечаются «Нет в наличии» с сохранением старой цены и Тир 1.
- Встроено автообновление напрямую с GitHub Releases (`FidRay16/lenta-tierlist`).
- Добавлен готовый скрипт безопасной неразрушающей синхронизации с Google Таблицей (`tools/google_apps_script_sync.gs`).
- В `.github/workflows/build.yml` запускается `flutter test test/tier_calculator_test.dart` на обеих платформах.

## Выпуск релиза
```bash
git tag v0.2.0
git push origin v0.2.0
```
