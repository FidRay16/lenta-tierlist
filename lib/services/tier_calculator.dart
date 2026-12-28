/// Расчёт «Тир 2 (Выгода)» по матрице 4×4 на устройстве.
///
/// Пороги цены за грамм (₽/г):
/// - Очень дёшево: < 1.30
/// - Адекватно:    1.30–2.00
/// - Дороговато:   2.01–2.80
/// - Оверпрайс:    > 2.80
class TierCalculator {
  static const List<String> order = ['Отлично', 'Хорошо', 'Норм', 'Трэш'];

  static String priceZone(double ppg) {
    if (ppg < 1.30) return '< 1.30 ₽/г';
    if (ppg <= 2.00) return '1.30–2.00 ₽/г';
    if (ppg <= 2.80) return '2.01–2.80 ₽/г';
    return '> 2.80 ₽/г';
  }

  static String calculateTier2({
    required String tier1,
    required double priceRub,
    required double weightG,
  }) {
    if (weightG <= 0 || priceRub <= 0) return 'Трэш';
    final ppg = priceRub / weightG;

    switch (tier1) {
      case 'Отлично':
        if (ppg <= 2.00) return 'Отлично';
        if (ppg <= 2.80) return 'Хорошо';
        return 'Норм';
      case 'Хорошо':
        if (ppg < 1.30) return 'Отлично';
        if (ppg <= 2.00) return 'Хорошо';
        if (ppg <= 2.80) return 'Норм';
        return 'Трэш';
      case 'Норм':
        if (ppg < 1.30) return 'Хорошо';
        if (ppg <= 2.00) return 'Норм';
        return 'Трэш';
      case 'Трэш':
      default:
        if (ppg < 1.30) return 'Норм';
        return 'Трэш';
    }
  }
}
