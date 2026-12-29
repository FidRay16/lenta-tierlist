import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/chocolate_item.dart';
import 'price_normalizer.dart';
import 'tier_calculator.dart';

class SyncResult {
  final bool success;
  final String message;

  const SyncResult({required this.success, required this.message});
}

/// Безопасная неразрушающая отправка цен (в рублях) и сводки в Google Apps Script.
class SyncService {
  double _round2(double v) => (v * 100.0).roundToDouble() / 100.0;

  Future<SyncResult> pushPricesToSheet({
    required String gasWebAppUrl,
    required StoreInfo store,
    required List<ChocolateItem> items,
    PriceRefreshReport? report,
  }) async {
    final trimmed = gasWebAppUrl.trim();
    if (trimmed.isEmpty) {
      return const SyncResult(
        success: false,
        message: 'URL Apps Script не указан — добавьте ссылку в Настройках.',
      );
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || (!uri.isScheme('https') && !uri.isScheme('http'))) {
      return const SyncResult(
        success: false,
        message: 'Некорректный URL Google Apps Script.',
      );
    }

    final payload = {
      'store_id': store.storeId,
      'store_label': store.displayLabel,
      'currency': 'RUB',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      if (report != null)
        'summary': {
          'updated_count': report.updatedCount,
          'unchanged_count': report.unchangedCount,
          'out_of_stock_count': report.outOfStockCount,
        },
      'items': items.map((it) {
        final safeCard = it.priceCard > 0
            ? _round2(PriceNormalizer.normalizeLentaPrice(it.priceCard))
            : 0.0;
        final safeReg = it.priceReg > 0
            ? _round2(PriceNormalizer.normalizeLentaPrice(it.priceReg))
            : 0.0;
        final safeEff = safeCard > 0 ? safeCard : safeReg;
        return {
          'sku': it.sku,
          'name': it.name,
          'type': it.type,
          'sugar_free': it.sugarFree,
          'tier1': it.tier1,
          'tier2': TierCalculator.calculateTier2(
            tier1: it.tier1,
            priceRub: safeEff,
            weightG: it.weightG,
          ),
          'weight_g': it.weightG,
          'price_card': safeCard,
          'price_reg': safeReg,
          'in_stock': it.inStock,
          'url': it.url,
        };
      }).toList(),
    };

    try {
      final res = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json; charset=utf-8'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 30));

      if (res.statusCode == 200) {
        try {
          final body = jsonDecode(res.body);
          if (body is Map<String, dynamic>) {
            if (body['ok'] == false) {
              return SyncResult(
                success: false,
                message: 'Ошибка таблицы: ${body['error'] ?? 'неизвестная ошибка'}',
              );
            }
            final upd = body['updated'];
            if (upd != null) {
              return SyncResult(
                success: true,
                message: 'Синхронизировано с таблицей (обновлено: $upd SKU).',
              );
            }
          }
        } catch (_) {
          // Если Apps Script вернул HTML-страницу редиректа вместо JSON
        }
        return const SyncResult(
          success: true,
          message: 'Синхронизировано с таблицей.',
        );
      }

      if (res.statusCode == 302) {
        return const SyncResult(
          success: true,
          message: 'Синхронизировано с таблицей.',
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
