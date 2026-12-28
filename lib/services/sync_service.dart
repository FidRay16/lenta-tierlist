import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/chocolate_item.dart';
import 'tier_calculator.dart';

class SyncResult {
  final bool success;
  final String message;

  const SyncResult({required this.success, required this.message});
}

/// Безопасная неразрушающая отправка обновлённых цен в Google Apps Script.
class SyncService {
  Future<SyncResult> pushPricesToSheet({
    required String gasWebAppUrl,
    required StoreInfo store,
    required List<ChocolateItem> items,
  }) async {
    final trimmed = gasWebAppUrl.trim();
    if (trimmed.isEmpty) {
      return const SyncResult(
        success: false,
        message: 'Не указан URL веб-приложения Google Apps Script.',
      );
    }

    final payload = {
      'store_id': store.storeId,
      'store_label': store.displayLabel,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'items': items
          .map((it) => {
                'sku': it.sku,
                'name': it.name,
                'type': it.type,
                'sugar_free': it.sugarFree,
                'tier1': it.tier1,
                'tier2': TierCalculator.calculateTier2(
                  tier1: it.tier1,
                  priceRub: it.effectivePrice,
                  weightG: it.weightG,
                ),
                'weight_g': it.weightG,
                'price_card': it.priceCard,
                'price_reg': it.priceReg,
                'in_stock': it.inStock,
                'url': it.url,
              })
          .toList(),
    };

    try {
      final res = await http
          .post(
            Uri.parse(trimmed),
            headers: {'Content-Type': 'application/json; charset=utf-8'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 30));

      if (res.statusCode == 200 || res.statusCode == 302) {
        return SyncResult(
          success: true,
          message: 'Отправлено ${items.length} SKU в Google Таблицу.',
        );
      }
      return SyncResult(
        success: false,
        message: 'Ошибка синхронизации: HTTP ${res.statusCode}',
      );
    } catch (e) {
      return SyncResult(
        success: false,
        message: 'Ошибка сети при отправке в таблицу: $e',
      );
    }
  }
}
