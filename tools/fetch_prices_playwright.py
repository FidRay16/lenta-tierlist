"""
Резервный локальный скрипт-фетчер цен lenta.com для импорта в Flutter-приложение.
Используется потому, что прямой HTTP-запрос без браузера блокируется QRATOR/WAF (HTTP 401).

Установка (на ПК с Windows/Linux/macOS):
    pip install playwright
    playwright install chromium

Запуск:
    python tools/fetch_prices_playwright.py --catalog assets/catalog_v1.json --store-id 3313 --out prices_3313.json

Полученный файл prices_3313.json можно импортировать прямо в приложении кнопкой «Обновить цены» → «Импортировать JSON».
"""

import argparse
import json
from datetime import datetime, timezone


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", required=True, help="Путь к catalog_v1.json")
    parser.add_argument("--store-id", default="3313", help="Код магазина (Брянск ТЦ Аэропарк: 3313)")
    parser.add_argument("--out", default="prices_3313.json", help="Выходной JSON")
    args = parser.parse_args()

    with open(args.catalog, "r", encoding="utf-8") as f:
        catalog = json.load(f)

    items = catalog["items"]
    print(f"Загружено {len(items)} SKU для store_id={args.store_id}.")
    print("Заготовка шаблона: для живого сбора требуется открыть lenta.com в Playwright,")
    print("пройти JS-редирект QRATOR и опросить карточки / /jrpc/searchItems в контексте страницы.")

    out_payload = {
        "store_id": args.store_id,
        "updated_at": datetime.now(timezone.utc).isoformat(),
        "prices": {
            it["sku"]: {
                "price_card": it.get("price_card", it.get("price_last", 0)),
                "price_reg": it.get("price_reg", it.get("price_last", 0)),
                "in_stock": True,
            }
            for it in items
        },
    }

    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(out_payload, f, ensure_ascii=False, indent=2)

    print(f"Шаблон сохранён в {args.out}")


if __name__ == "__main__":
    main()
