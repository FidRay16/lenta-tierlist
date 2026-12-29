import 'package:flutter_test/flutter_test.dart';
import 'package:lenta_chocolate_tierlist/constants.dart';
import 'package:lenta_chocolate_tierlist/models/chocolate_item.dart';
import 'package:lenta_chocolate_tierlist/services/update_service.dart';

void main() {
  test('Версия приложения v0.3.2 и сравнение версий', () {
    expect(kAppVersion, '0.3.2');
    expect(kPriceCacheSchemaVersion, greaterThanOrEqualTo(2));
    expect(UpdateService.isNewerVersion('0.3.3', '0.3.2'), true);
    expect(UpdateService.isNewerVersion('v0.4.0', '0.3.2'), true);
    expect(UpdateService.isNewerVersion('0.3.2', '0.3.2'), false);
    expect(UpdateService.isNewerVersion('0.3.1', '0.3.2'), false);
  });

  test('Подсчёт разницы цены в журнале изменений', () {
    const item = PriceChangeItem(
      sku: '916151',
      name: 'Шоколад темный СПАРТАК 43% 75г',
      oldPrice: 100,
      newPrice: 90,
      newTier2: 'Отлично',
      inStock: true,
    );
    expect(item.diffRub, -10);
    expect(item.diffPct, -10);
  });
}
