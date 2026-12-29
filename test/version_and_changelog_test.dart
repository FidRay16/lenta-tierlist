import 'package:flutter_test/flutter_test.dart';
import 'package:lenta_chocolate_tierlist/constants.dart';
import 'package:lenta_chocolate_tierlist/models/chocolate_item.dart';
import 'package:lenta_chocolate_tierlist/services/update_service.dart';

void main() {
  test('Версия приложения v0.3.3 и сравнение версий', () {
    expect(kAppVersion, '0.3.3');
    expect(kPriceCacheSchemaVersion, greaterThanOrEqualTo(2));
    expect(UpdateService.isNewerVersion('0.3.4', '0.3.3'), true);
    expect(UpdateService.isNewerVersion('v0.4.0', '0.3.3'), true);
    expect(UpdateService.isNewerVersion('0.3.3', '0.3.3'), false);
    expect(UpdateService.isNewerVersion('0.3.2', '0.3.3'), false);
  });

  test('Подсчёт разницы цены и списки вкладок в журнале изменений', () {
    const changed = PriceChangeItem(
      sku: '916151',
      name: 'Шоколад темный СПАРТАК 43% 75г',
      oldPrice: 100,
      newPrice: 90,
      newTier2: 'Отлично',
      inStock: true,
    );
    const unchanged = PriceChangeItem(
      sku: '111111',
      name: 'Шоколад молочный 100г',
      oldPrice: 150,
      newPrice: 150,
      newTier2: 'Хорошо',
      inStock: true,
    );
    const oos = PriceChangeItem(
      sku: '222222',
      name: 'Шоколад горький 90г',
      oldPrice: 180,
      newPrice: 180,
      newTier2: 'Норм',
      inStock: false,
    );

    expect(changed.diffRub, -10);
    expect(changed.diffPct, -10);

    const report = PriceRefreshReport(
      timestampIso: '2026-12-29T12:00:00Z',
      storeLabel: 'Брянск, Объездная ул., 30 (ТЦ Аэропарк) (ID: 3313)',
      updatedCount: 1,
      unchangedCount: 1,
      outOfStockCount: 1,
      changes: [changed],
      unchangedItems: [unchanged],
      outOfStockItems: [oos],
    );

    final decoded = PriceRefreshReport.fromJson(report.toJson());
    expect(decoded.changes.length, 1);
    expect(decoded.unchangedItems.length, 1);
    expect(decoded.outOfStockItems.length, 1);
    expect(decoded.outOfStockItems.first.inStock, false);
  });
}
