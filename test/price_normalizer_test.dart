import 'package:flutter_test/flutter_test.dart';
import 'package:lenta_chocolate_tierlist/services/price_normalizer.dart';

void main() {
  group('Нормализация цен lenta.com (копейки -> рубли)', () {
    test('Целые копейки переводятся в рубли', () {
      expect(PriceNormalizer.normalizeLentaPrice(17999), 179.99);
      expect(PriceNormalizer.normalizeLentaPrice(18999), 189.99);
      expect(PriceNormalizer.normalizeLentaPrice(5499), 54.99);
      expect(PriceNormalizer.normalizeLentaPrice(29900), 299.00);
      expect(PriceNormalizer.normalizeLentaPrice(269499), 2694.99);
    });

    test('Уже нормализованные рубли не делятся повторно', () {
      expect(PriceNormalizer.normalizeLentaPrice(179.99), 179.99);
      expect(PriceNormalizer.normalizeLentaPrice(89.99), 89.99);
      expect(PriceNormalizer.normalizeLentaPrice(180), 180.0);
    });

    test('Детектор битого кэша ловит цены x100 и > 3000 при базе < 1000', () {
      expect(PriceNormalizer.isCorruptedPrice(17999, 180), true);
      expect(PriceNormalizer.isCorruptedPrice(18999, 190), true);
      expect(PriceNormalizer.isCorruptedPrice(3500, 250), true);
      expect(PriceNormalizer.isCorruptedPrice(179.99, 180), false);
      expect(PriceNormalizer.isCorruptedPrice(2694.99, 2694.99), false);
    });

    test('Санитизация откатывает битые цены к базовой цене каталога', () {
      expect(PriceNormalizer.sanitizeCachedPrice(17999, 180), 180);
      expect(PriceNormalizer.sanitizeCachedPrice(3500, 250), 250);
      expect(PriceNormalizer.sanitizeCachedPrice(179.99, 180), 179.99);
      expect(PriceNormalizer.sanitizeCachedPrice(0, 180), 180);
    });
  });
}
