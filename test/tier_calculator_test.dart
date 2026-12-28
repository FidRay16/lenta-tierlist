import 'package:flutter_test/flutter_test.dart';
import 'package:lenta_chocolate_tierlist/services/tier_calculator.dart';

void main() {
  group('Матрица 4x4 Тир 2 (Выгода)', () {
    test('Тир 1 Отлично', () {
      expect(TierCalculator.calculateTier2(tier1: 'Отлично', priceRub: 120, weightG: 100), 'Отлично');
      expect(TierCalculator.calculateTier2(tier1: 'Отлично', priceRub: 200, weightG: 100), 'Отлично');
      expect(TierCalculator.calculateTier2(tier1: 'Отлично', priceRub: 250, weightG: 100), 'Хорошо');
      expect(TierCalculator.calculateTier2(tier1: 'Отлично', priceRub: 300, weightG: 100), 'Норм');
    });

    test('Тир 1 Хорошо', () {
      expect(TierCalculator.calculateTier2(tier1: 'Хорошо', priceRub: 129, weightG: 100), 'Отлично');
      expect(TierCalculator.calculateTier2(tier1: 'Хорошо', priceRub: 180, weightG: 100), 'Хорошо');
      expect(TierCalculator.calculateTier2(tier1: 'Хорошо', priceRub: 280, weightG: 100), 'Норм');
      expect(TierCalculator.calculateTier2(tier1: 'Хорошо', priceRub: 281, weightG: 100), 'Трэш');
    });

    test('Тир 1 Норм', () {
      expect(TierCalculator.calculateTier2(tier1: 'Норм', priceRub: 120, weightG: 100), 'Хорошо');
      expect(TierCalculator.calculateTier2(tier1: 'Норм', priceRub: 200, weightG: 100), 'Норм');
      expect(TierCalculator.calculateTier2(tier1: 'Норм', priceRub: 201, weightG: 100), 'Трэш');
    });

    test('Тир 1 Трэш (потолок Норм)', () {
      expect(TierCalculator.calculateTier2(tier1: 'Трэш', priceRub: 129, weightG: 100), 'Норм');
      expect(TierCalculator.calculateTier2(tier1: 'Трэш', priceRub: 130, weightG: 100), 'Трэш');
      expect(TierCalculator.calculateTier2(tier1: 'Трэш', priceRub: 300, weightG: 100), 'Трэш');
    });
  });
}
