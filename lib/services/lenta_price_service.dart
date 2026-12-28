import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/chocolate_item.dart';

enum PriceUpdateMode {
  /// Прямой HTTP-запрос. Внимание: lenta.com защищён QRATOR/WAF —
  /// запросы к каталогу без браузерных cookie отдают HTTP 401.
  directHttp,

  /// Резервный режим: импорт JSON-файла цен, собранного локальным скриптом
  /// (tools/fetch_prices_playwright.py) с прохождением QRATOR в браузере.
  importJsonFile,

  /// Заготовка под WebView-режим (сбор cookie QRATOR прямо внутри приложения).
  webViewBridge,
}

class PriceFetchResult {
  final bool success;
  final String message;
  final Map<String, PriceSnapshot> prices;
  final bool blockedByAntiBot;

  const PriceFetchResult({
    required this.success,
    required this.message,
    required this.prices,
    this.blockedByAntiBot = false,
  });
}

/// Сервис обновления цен для выбранного магазина lenta.com.
///
/// Подтверждённый статус на 28.12.2026:
/// - Магазин Брянск, Объездная ул., 30 (ТЦ Аэропарк): предполагаемый storeId = 3313
///   (подтверждён в открытом репозитории Far-g-Us/price_aggregator).
/// - Прямой доступ к каталогу `lenta.com/catalog/...` и `api-gateway` блокируется
///   QRATOR/WAF (HTTP 401 / перенаправление с установкой cookie через JS).
/// - Для стабильного обновления цен предусмотрены резервные режимы:
///   импорт JSON из локального Playwright-скрипта и заготовка WebView-сессии.
class LentaPriceService {
  /// Проверка доступности прямого эндпоинта. Не обходит антибот и честно
  /// возвращает причину блокировки, если сервер отдал 401/403.
  Future<PriceFetchResult> fetchDirect({
    required StoreInfo store,
    required List<ChocolateItem> items,
  }) async {
    try {
      final probeUri = Uri.parse('https://lenta.com/api/v1/stores/');
      final res = await http.get(
        probeUri,
        headers: {
          'Accept': 'application/json',
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        },
      ).timeout(const Duration(seconds: 12));

      if (res.statusCode == 401 || res.statusCode == 403) {
        return PriceFetchResult(
          success: false,
          blockedByAntiBot: true,
          prices: const {},
          message:
              'lenta.com заблокировал прямой запрос (HTTP ${res.statusCode}, защита QRATOR/WAF). '
              'Используйте импорт JSON из tools/fetch_prices_playwright.py или будущий WebView-режим.',
        );
      }

      if (res.statusCode != 200) {
        return PriceFetchResult(
          success: false,
          prices: const {},
          message: 'Неожиданный ответ сервера: HTTP ${res.statusCode}.',
        );
      }

      return const PriceFetchResult(
        success: false,
        prices: {},
        message:
            'Соединение установлено, но схема пакетного запроса цен для storeId требует '
            'живой проверки заголовков /jrpc/searchItems в браузерной сессии.',
      );
    } catch (e) {
      return PriceFetchResult(
        success: false,
        prices: const {},
        message: 'Не удалось выполнить прямой запрос: $e',
      );
    }
  }

  /// Импорт цен из JSON-файла, сформированного локальным скриптом-фетчером:
  /// {
  ///   "store_id": "3313",
  ///   "updated_at": "2026-12-28T16:00:00Z",
  ///   "prices": {
  ///     "916151": { "price_card": 89.99, "price_reg": 115.78, "in_stock": true }
  ///   }
  /// }
  Future<PriceFetchResult> importFromJsonFile(String filePath) async {
    try {
      final raw = await File(filePath).readAsString();
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final updatedAt = (map['updated_at'] ?? DateTime.now().toIso8601String()).toString();
      final rawPrices = map['prices'] as Map<String, dynamic>? ?? {};

      final parsed = <String, PriceSnapshot>{};
      rawPrices.forEach((sku, value) {
        if (value is Map<String, dynamic>) {
          parsed[sku] = PriceSnapshot(
            priceCard: (value['price_card'] as num?)?.toDouble() ?? 0.0,
            priceReg: (value['price_reg'] as num?)?.toDouble() ?? 0.0,
            inStock: value['in_stock'] as bool?,
            updatedAt: (value['updated_at'] ?? updatedAt).toString(),
          );
        }
      });

      if (parsed.isEmpty) {
        return const PriceFetchResult(
          success: false,
          prices: {},
          message: 'В выбранном JSON нет записей в поле "prices".',
        );
      }

      return PriceFetchResult(
        success: true,
        prices: parsed,
        message: 'Импортировано цен: ${parsed.length} SKU.',
      );
    } catch (e) {
      return PriceFetchResult(
        success: false,
        prices: const {},
        message: 'Ошибка чтения JSON цен: $e',
      );
    }
  }
}
