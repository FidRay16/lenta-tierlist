# Тир-лист шоколада lenta.com (Android APK + Windows EXE)

Отдельный кроссплатформенный Flutter-проект с локальным кэшем цен, матрицей «Тир 2 (Выгода)» 4×4 и обновлением базы `catalog_v1.json` без переустановки приложения.

> **Важно:** существующая Google-таблица «Реестр шоколада lenta.com», файл `lenta_tierlist_v6.html` и расписание по понедельникам **не изменяются** — база `catalog_v1.json` (482 SKU) снята в режиме read-only.

## Что выяснено по lenta.com и Брянску
- **Магазин Брянск, Объездная ул., 30 (ТЦ Аэропарк):** `storeId = 3313` (подтверждён в открытом репозитории `Far-g-Us/price_aggregator`).
- **Антибот-защита:** прямой HTTP-запрос к каталогу `lenta.com` и `api-gateway` блокируется **QRATOR/WAF** (`HTTP 401`, требуется JS-установка cookie).
- Поэтому в `LentaPriceService` заложены:
  1. Проверка прямого запроса с честным сообщением о блокировке QRATOR;
  2. Рабочий резервный импорт JSON цен из локального скрипта `tools/fetch_prices_playwright.py`;
  3. Заготовка под WebView-режим внутри приложения.

## Как собрать APK и EXE автоматически
1. Создайте новый репозиторий на GitHub и загрузите содержимое этой папки.
2. Для ручного запуска перейдите в **Actions → Build Android APK & Windows EXE → Run workflow**.
3. Для публикации в **GitHub Releases** поставьте тег, например:
   ```bash
   git tag v0.1.0
   git push origin v0.1.0
   ```
   Workflow автоматически сгенерирует папки `android/` и `windows/` (если их нет), прогонит `flutter test`, соберёт `app-release.apk` и `lenta-chocolate-windows-x64.zip`.
